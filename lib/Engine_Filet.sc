// Engine_Filet -- a net cast over the last two minutes of what you play.
//
// THE EAR. The microphone (or the demo player) is written all the time into
// a ring of two minutes, in memory only. Onsets (rcomplex, with a second
// detector on the lows) mark each note or stroke; the script hears each one
// with its place in the ring, and 25 times a second the level and where
// the ring is.
//
// THE CATCH. `catch` copies a stretch of the ring into one of four loop
// buffers, after a little of what came before it, and bakes the seam: the
// last 20 ms of the loop are crossfaded into what was played just before
// its start, so the loop closes without a click, here and in any file made
// of it. The script first asks for the exact attack near each end
// (`attack`): the detector hears late. A loop caught from the microphone
// is then brought to the level of the demo's (-8 dBFS at its peak, by 40
// dB at most, never down): a phone's microphone caught loops 35 dB
// quieter than the demo player's.
//
// THE LOOPS. One clock, a bar long, runs for all; each loop is k of its
// bars long and reads its buffer from the clock, so all stay in step. The
// clock starts in phase with the playing the first loop was caught from
// (`lat`, the time from what you hear to what the microphone hears), so
// the loop comes in where your next bar would have.
//
//   catch(i, pos, len, xf)      ring frames pos to pos+len into loop i, the
//                               seam xf frames (/filet/caught i pos len g: g
//                               what a take from the microphone was raised by)
//   clock(start, base, cycle, lat)   the clock: a bar of base frames, in phase
//                               with a loop of cycle frames from the ring frame
//                               start, lat frames late (start < 0: from 0)
//   loop(i, base, k, n0, on)    loop i: k bars of the clock, its first bar the
//                               one numbered n0 (mod k); on 0 stops it
//   loop_level(i, x), loop_pan(i, x), stop()
//   scan(kind, i, len)          64 peaks of loop i (kind 0) or notebook page i
//                               (kind 1) (/filet/wave kind i index peak)
//   book(j, i, len), unbook(j, i)   loop i to notebook page j, and back
//                               (/filet/booked j; /filet/caught i -2 0)
//   attack(id, pos)             the exact attack near ring frame pos
//                               (/filet/attack id frame)
//   keep(j, len, path), recall(j, len, path)   a notebook page to and from a
//                               file, a loop by itself (/filet/booked j)
//   ping()                      a click, to measure the way back (/filet/ping
//                               frame: where the ring was when it left)
//   listen(on), mic(on), micgain(x), thresh(x)
//   note(voice, freq, vel, dur) the demo player (0 marimba 1 bass 2 reed)
//   demo_level(x), fx(name, x), space(x), level(x)
//
//   to the script (OSC, port 10111):
//   /filet/on id pos t peak centroid low
//   /filet/rms t pos level samplerate ringframes
//   /filet/turn n pos phase     bar n of the clock: it began phase frames
//                               before the ring frame pos

Engine_Filet : CroneEngine {
	classvar <nLoops = 4, <nPages = 8, <ringSecs = 120, <loopSecs = 24;
	// the peak of the demo player's loops, where a microphone's are brought
	classvar <takeLevel = 0.4, <maxLift = 100;
	var ring, loops, books, ringFrames, loopFrames, sr, xf, demoBus, posBus, phaseBus, countBus, bus, sendBus,
		grpD, ear, grpC, grpL, clockNode, loopNodes, master, lua, osc, levels, pans, demoLevel = 1, micOn = false;

	*new { arg context, doneCallback;
		^super.new(context, doneCallback);
	}

	*defs {
		var demoOut = { arg sig;
			Out.ar(\out.ir(0), sig);
			Out.ar(\room.ir(0), Pan2.ar(sig * \hear.ir(0.6), \pan.ir(0)));
		};
		^[
			// ------------------------------------------------------------ the ear
			SynthDef(\filet_ear, {
				var mic = SoundIn.ar(0) * \micgain.kr(1).lag(0.1) * \mic.kr(0).lag(0.05);
				var in = mic + In.ar(\demo.ir(0));
				var run = \run.kr(1);
				var ph = Phasor.ar(0, run, 0, BufFrames.ir(\ring.ir(0)));
				// (Amplitude.kr on an audio input runs its times 64 times too fast)
				var tot = A2K.kr(Amplitude.ar(in, 0.001, 0.03));
				// THE EAR HEARS A QUIET ROOM. The room's floor is the level's
				// low (it falls at once and rises 10 dB a second); what the
				// detectors listen to is lifted until that floor is at -48
				// dBFS, by 30 dB at most: a phone's microphone, with no gain
				// control of its own, finds the onsets a studio one does. An
				// onset then counts only if it stands out of the floor, by 6
				// dB at the default sensitivity (4 to 11): lifted, the room's
				// own noise would be heard as notes. The ring is not lifted.
				// (Measured with a synthetic microphone: taps at -45 dBFS in
				// a -65 dBFS room, 26 heard of 26, were 19; at -55, 25, were
				// 9; the room alone, nothing, as before; the demo player
				// unchanged.)
				var quiet = LagUD.kr(tot, 6, 0.15).max(1e-6);
				var lift = (0.004 / quiet).clip(1, 31.6).lag(0.5);
				var chain = FFT(LocalBuf(512), in * lift, 0.5, 1);
				var low = A2K.kr(Amplitude.ar(LPF.ar(LPF.ar(in, 200), 200), 0.001, 0.03)) * lift;
				var lowOn = low > ((LagUD.kr(low, 0.06, 0.12) * 2.2) + 0.012);
				var onset = Trig1.kr(((Onsets.kr(chain, \thresh.kr(0.3), \rcomplex, 0.8, 0.05, 8, 11) + lowOn) > 0) * run, 0.05);
				var lw = DelayN.kr(tot, 0.02, 512 / SampleRate.ir);
				var w = Lag.kr(lw, 0.012).max(1e-6);
				var cen = Lag.kr(SpecCentroid.kr(chain) * lw, 0.012) / w;
				var now = Sweep.kr(0, 1);
				var pos = A2K.kr(Latch.ar(ph, K2A.ar(onset)));
				var d1 = TDelay.kr(onset, 0.03);
				var stands = Peak.kr(tot, onset) > (Latch.kr(quiet, onset) * (\thresh.kr(0.3) * 6).clip(1.6, 3.6));
				BufWr.ar(in, \ring.ir(0), ph);
				Out.ar(\posBus.ir(0), ph);
				SendReply.kr(d1 * stands, '/filet/on', [PulseCount.kr(onset), pos, Latch.kr(now, onset),
					Peak.kr(tot, onset), cen, Peak.kr(low / lift, onset)]);
				SendReply.kr(Impulse.kr(25), '/filet/rms', [now, A2K.kr(ph), A2K.kr(Amplitude.ar(in, 0.003, 0.08)),
					SampleRate.ir, BufFrames.ir(\ring.ir(0))]);
			}),

			// the clock: a bar long; its phase and its count of bars on two
			// buses, each bar told with where the ring was. It starts in phase
			// with the catch: the loop (`cycle` frames from ring frame `start`)
			// goes on where the playing would have, `lat` frames late. (The
			// ring position is latched one sample in: a trigger on the very
			// first sample is not seen by every UGen.)
			SynthDef(\filet_clock, {
				var base = \base.ir(48000), cycle = \cycle.ir(48000), ringLen = \ringLen.ir(48000);
				var rpos = In.ar(\posBus.ir(0));
				var t1 = Delay1.ar(Impulse.ar(0)), t2 = Delay1.ar(t1);
				var pl = (Latch.ar(rpos, t1) - \start.ir(0) + \lat.ir(0)).wrap(0, ringLen).mod(cycle) * \sync.ir(1);
				var c0 = (pl / base).floor;
				var ph = (Phasor.ar(0, 1, 0, base) - 1 + pl - (c0 * base)).mod(base);
				var ok = PulseCount.ar(t2) > 0;
				var wrap = (ph < Delay1.ar(ph)) * ok;
				var count = PulseCount.ar(wrap) + Latch.ar(c0, t2);
				Out.ar(\phase.ir(0), ph);
				Out.ar(\count.ir(0), count);
				SendReply.ar(wrap + t2, '/filet/turn', [count, rpos, ph]);
			}),

			// a loop: k bars of the clock (its seam is in the buffer)
			SynthDef(\filet_loop, {
				var b = \buf.ir(0), base = \base.ir(48000), k = \k.ir(1);
				var ph = In.ar(\phase.ir(0)), cnt = In.ar(\count.ir(0));
				var idx = ((cnt - \n0.ir(0)).mod(k) * base) + ph;
				var sig = BufRd.ar(1, b, idx + \xf.ir(960), 1, 4);
				var gate = EnvGen.kr(Env.asr(0.02, 1, 0.05), \gate.kr(1), doneAction: 2);
				sig = sig * \level.kr(1).lag(0.08) * gate;
				sig = Pan2.ar(sig, \pan.kr(0).lag(0.08));
				Out.ar(\out.ir(0), sig);
				Out.ar(\fx.ir(0), sig * \send.kr(0.12));
			}),

			// the outline of a loop (or a page of the notebook): 64 peaks, read
			// in a quarter of a second
			SynthDef(\filet_scan, {
				var b = \buf.ir(0), dur = 0.25;
				var sig = PlayBuf.ar(1, b, (\len.ir(48000) / SampleRate.ir) / dur * BufRateScale.ir(b), 1, \from.ir(0), 0);
				var tick = Impulse.kr(64 / dur);
				var pk = Peak.kr(sig.abs, Delay1.kr(tick));
				SendReply.kr(tick, '/filet/wave', [\kind.ir(0), \i.ir(0), PulseCount.kr(tick), pk]);
				Line.kr(0, 0, dur + 0.03, doneAction: 2);
			}),

			// the peak of a catch: every sample, read 64 at a time (a loop of
			// 24 s in 0.37 s)
			SynthDef(\filet_peak, {
				var b = \buf.ir(0), from = \from.ir(0), steps = (\n.ir(64).max(64) / 64).ceil;
				var dur = steps / SampleRate.ir;
				var k = Line.ar(0, steps, dur).floor * 64 + from;
				var m = Array.fill(64, { arg j; BufRd.ar(1, b, k + j, 0, 1).abs }).reduce(\max);
				var done = TDelay.kr(Impulse.kr(0), dur + 0.005);
				SendReply.kr(done, '/filet/peak', [\id.ir(0), A2K.kr(Peak.ar(m))]);
				FreeSelf.kr(TDelay.kr(done, 0.01));
			}),

			// a click, and where the ring was when it left
			SynthDef(\filet_ping, {
				var env = EnvGen.ar(Env.perc(0.0005, 0.03), doneAction: 2);
				var sig = (SinOsc.ar(2400) + (WhiteNoise.ar * 0.3)) * env * 0.4;
				SendReply.ar(Impulse.ar(0), '/filet/ping', [In.ar(\posBus.ir(0))]);
				Out.ar(\out.ir(0), sig.dup);
			}),

			// ------------------------------------------------- the demo player
			// a marimba: the bar's first modes (tuned 1 : 4 : 10), a tube under
			// it that sustains the fundamental, a mallet that is harder when
			// struck harder
			SynthDef(\filet_d_marimba, {
				var f = \freq.ir(440), v = \vel.ir(0.8);
				var hard = v.linlin(0.3, 1, 1500, 5000);
				var exc = LPF.ar(WhiteNoise.ar, hard) * EnvGen.ar(Env.perc(0.0003, 0.0035)) + (Impulse.ar(0) * 0.3);
				var bar = Klank.ar(`[[1, 3.99, 9.9, 15.1], [1, 0.35, 0.12, 0.04], [0.55, 0.18, 0.06, 0.03]], exc, f);
				var tube = Ringz.ar(exc, f, 0.9 * \dur.ir(1).clip(0.4, 1.4)) * 0.18;
				var sig = LeakDC.ar(bar * 0.22 + tube) * v * 0.32;
				demoOut.(sig);
				Line.kr(0, 0, 1.8, doneAction: 2);
			}),
			// a bass: a plucked string, round, with the thump of the finger
			SynthDef(\filet_d_bass, {
				var f = \freq.ir(110), v = \vel.ir(0.8), d = \dur.ir(0.4);
				var sig = Pluck.ar(LPF.ar(WhiteNoise.ar, 1800), Impulse.ar(0), 0.05, 1 / f, 2.5, 0.45);
				var thump = SinOsc.ar(f) * EnvGen.ar(Env.perc(0.002, 0.12)) * 0.5;
				sig = LPF.ar(sig + thump, v.linlin(0.3, 1, 600, 1400)) * EnvGen.ar(Env([1, 1, 0], [d.max(0.05), 0.07]));
				demoOut.(LeakDC.ar(sig) * v * 0.88);
				Line.kr(0, 0, d + 0.2, doneAction: 2);
			}),
			// a reed: odd harmonics from a square, the breath in it, a vibrato
			// that comes in on long notes
			SynthDef(\filet_d_reed, {
				var f = \freq.ir(660), v = \vel.ir(0.8), d = \dur.ir(0.3);
				var vib = SinOsc.kr(5.2, 0, 0.005 * EnvGen.kr(Env([0, 0, 1], [0.25, 0.3])));
				var env = EnvGen.ar(Env([0, 1, 0.75, 0], [0.025, d.max(0.06), 0.09], [2, -1, -3]));
				var sig = Pulse.ar(f * (1 + vib), 0.5) + (BPF.ar(WhiteNoise.ar, f * 2, 0.5) * 0.25);
				sig = BLowPass.ar(sig, (f * v.linlin(0.3, 1, 2.5, 5)).min(9000), 0.6) * env * 0.132;
				demoOut.(sig * v);
				Line.kr(0, 0, d + 0.2, doneAction: 2);
			}),

			// ------------------------------------------------------- the master
			SynthDef(\filet_master, {
				var sig = In.ar(\in.kr(0), 2);
				var snd = In.ar(\sendIn.kr(0), 2);
				var comp = \comp.kr(0.2).lag(0.1).clip(0, 1);
				var thresh, slope, makeup, verb;
				sig = BLowShelf.ar(sig, 120, 1, \bass.kr(0).lag(0.1).clip(-15, 15));
				sig = BHiShelf.ar(sig, 5000, 1, \treble.kr(0).lag(0.1).clip(-15, 15));
				thresh = (-30 * comp).dbamp;
				slope = 1 / (1 + (5 * comp));
				makeup = thresh.pow((slope - 1) * 0.6);
				sig = Compander.ar(sig, sig[0].abs.max(sig[1].abs), thresh, 1, slope, 0.006, 0.1) * makeup;
				verb = FreeVerb2.ar(snd[0], snd[1], 1, \room.kr(0.6).clip(0, 1), \damp.kr(0.4).clip(0, 1));
				sig = sig + (verb * \space.kr(0.4));
				sig = Limiter.ar(LeakDC.ar(sig) * \level.kr(1).lag(0.1) * \trim.kr(0.9), 0.95, 0.01);
				Out.ar(\out.kr(0), sig);
			})
		]
	}

	alloc {
		var s = context.server;
		Engine_Filet.defs.do(_.add);
		sr = s.sampleRate ? 48000;
		xf = (0.02 * sr).asInteger;
		ringFrames = (ringSecs * sr).asInteger;
		loopFrames = (loopSecs * sr).asInteger;
		ring = Buffer.alloc(s, ringFrames, 1);
		loops = Array.fill(nLoops, { Buffer.alloc(s, loopFrames, 1) });
		books = Array.newClear(nPages);
		s.sync;
		bus = Bus.audio(s, 2);
		sendBus = Bus.audio(s, 2);
		demoBus = Bus.audio(s, 1);
		posBus = Bus.audio(s, 1);
		phaseBus = Bus.audio(s, 1);
		countBus = Bus.audio(s, 1);
		grpD = Group.head(context.xg);
		ear = Synth.after(grpD, \filet_ear, [\demo, demoBus, \ring, ring, \posBus, posBus]);
		grpC = Group.after(ear);
		grpL = Group.after(grpC);
		master = Synth.tail(context.xg, \filet_master, [\in, bus, \sendIn, sendBus, \out, context.out_b]);
		loopNodes = Array.newClear(nLoops);
		levels = Array.fill(nLoops, 1);
		pans = Array.fill(nLoops, 0);
		lua = NetAddr("127.0.0.1", 10111);
		osc = ['/filet/on', '/filet/rms', '/filet/turn', '/filet/wave', '/filet/ping'].collect({ arg path;
			OSCFunc({ arg msg; lua.sendMsg(path, *msg[3..]) }, path)
		});

		// the attack near a ring frame: the first sample past a quarter of
		// the loudest in the 40 ms before it and the 10 ms after
		this.addCommand("attack", "if", { arg msg;
			var id = msg[1].asInteger, pos = msg[2].asInteger;
			var back = (0.04 * sr).asInteger, look = (0.05 * sr).asInteger;
			var from = (pos - back).wrap(0, ringFrames);
			if (from + look <= ringFrames) {
				ring.getn(from, look, { arg vals;
					var m = 0, i;
					vals.do({ arg x; m = m.max(x.abs) });
					i = vals.detectIndex({ arg x; x.abs >= (m * 0.25) }) ? back;
					lua.sendMsg('/filet/attack', id, (from + i - (0.001 * sr).asInteger).wrap(0, ringFrames));
				});
			} {
				lua.sendMsg('/filet/attack', id, pos);
			};
		});

		this.addCommand("catch", "iiii", { arg msg;
			var i = msg[1].asInteger.clip(0, nLoops - 1), pos = msg[2].asInteger;
			var len = msg[3].asInteger.clip(256, loopFrames - xf - 128), x = msg[4].asInteger.clip(16, xf);
			Routine.run({
				var a = (pos - xf).wrap(0, ringFrames), n = len + xf + 64, first, pre, tail, t0;
				loops[i].fill(0, loopFrames, 0);
				if (a + n <= ringFrames) {
					ring.copyData(loops[i], 0, a, n);
				} {
					first = ringFrames - a;
					ring.copyData(loops[i], 0, a, first);
					ring.copyData(loops[i], first, 0, n - first);
				};
				context.server.sync;
				// the seam: the loop's last x frames fade into the x frames
				// played just before its start
				loops[i].getn(xf - x, x, { arg v; pre = v });
				loops[i].getn(xf + len - x, x, { arg v; tail = v });
				context.server.sync;
				t0 = Main.elapsedTime;
				while { (pre.isNil or: { tail.isNil }) and: { Main.elapsedTime - t0 < 1 } } { 0.01.wait };
				if (pre.notNil and: { tail.notNil }) {
					loops[i].setn(xf + len - x, tail.collect({ arg y, k;
						var w = k / x;
						(y * (w * 0.5pi).cos) + (pre[k] * (w * 0.5pi).sin)
					}));
					context.server.sync;
				};
				lua.sendMsg('/filet/caught', i, pos, len, micOn.if({ this.raise(loops[i], 0, n) }, 1));
			}, clock: SystemClock);
		});

		this.addCommand("clock", "ifff", { arg msg;
			var start = msg[1].asInteger, base = msg[2].max(256), cycle = msg[3].max(256), lat = msg[4];
			if (clockNode.notNil) { clockNode.free };
			clockNode = Synth.head(grpC, \filet_clock, [\start, start.max(0), \sync, (start >= 0).asInteger,
				\base, base, \cycle, cycle, \lat, lat, \ringLen, ringFrames,
				\posBus, posBus, \phase, phaseBus, \count, countBus]);
		});

		this.addCommand("loop", "ifiii", { arg msg;
			var i = msg[1].asInteger.clip(0, nLoops - 1), base = msg[2].max(256);
			var k = msg[3].asInteger.clip(1, 16), n0 = msg[4].asInteger, on = msg[5].asInteger;
			if (loopNodes[i].notNil) { loopNodes[i].set(\gate, 0); loopNodes[i] = nil };
			if (on > 0) {
				loopNodes[i] = Synth.tail(grpL, \filet_loop, [\buf, loops[i], \base, base, \k, k, \n0, n0,
					\xf, xf, \level, levels[i], \pan, pans[i],
					\phase, phaseBus, \count, countBus, \out, bus, \fx, sendBus]);
			};
		});
		this.addCommand("loop_level", "if", { arg msg;
			var i = msg[1].asInteger.clip(0, nLoops - 1);
			levels[i] = msg[2].clip(0, 8);
			if (loopNodes[i].notNil) { loopNodes[i].set(\level, levels[i]) };
		});
		this.addCommand("loop_pan", "if", { arg msg;
			var i = msg[1].asInteger.clip(0, nLoops - 1);
			pans[i] = msg[2].clip(-1, 1);
			if (loopNodes[i].notNil) { loopNodes[i].set(\pan, pans[i]) };
		});
		this.addCommand("stop", "", {
			loopNodes.do({ arg n; if (n.notNil) { n.set(\gate, 0) } });
			loopNodes = Array.newClear(nLoops);
			if (clockNode.notNil) { clockNode.free; clockNode = nil };
		});

		this.addCommand("scan", "iii", { arg msg;
			var kind = msg[1].asInteger.clip(0, 1), i = msg[2].asInteger, b;
			b = (kind == 0).if({ loops[i.clip(0, nLoops - 1)] }, { books[i.clip(0, nPages - 1)] });
			if (b.notNil) {
				Synth.tail(grpL, \filet_scan, [\buf, b, \kind, kind, \i, i, \len, msg[3].asInteger.max(64),
					\from, (kind == 0).if(xf, 0)]);
			};
		});

		// the notebook: a catch copied out of its loop buffer, into a buffer
		// of its own length (/filet/booked j when it is there)
		this.addCommand("book", "iii", { arg msg;
			var j = msg[1].asInteger.clip(0, nPages - 1), i = msg[2].asInteger.clip(0, nLoops - 1);
			var n = msg[3].asInteger.clip(256, loopFrames - xf - 128) + 64;
			Routine.run({
				if (books[j].notNil) { books[j].free };
				books[j] = Buffer.alloc(context.server, n, 1);
				context.server.sync;
				loops[i].copyData(books[j], 0, xf, n);
				context.server.sync;
				lua.sendMsg('/filet/booked', j);
			}, clock: SystemClock);
		});
		// a page of the notebook back into loop i
		this.addCommand("unbook", "ii", { arg msg;
			var j = msg[1].asInteger.clip(0, nPages - 1), i = msg[2].asInteger.clip(0, nLoops - 1);
			if (books[j].notNil) {
				Routine.run({
					loops[i].fill(0, loopFrames, 0);
					context.server.sync;
					books[j].copyData(loops[i], xf, 0, books[j].numFrames.min(loopFrames - xf));
					context.server.sync;
					lua.sendMsg('/filet/caught', i, -2, 0);
				}, clock: SystemClock);
			};
		});
		this.addCommand("keep", "iis", { arg msg;
			var j = msg[1].asInteger.clip(0, nPages - 1), len = msg[2].asInteger.max(64);
			if (books[j].notNil) { books[j].write(msg[3].asString, "wav", "int16", len.min(books[j].numFrames), 0) };
		});
		this.addCommand("recall", "iis", { arg msg;
			var j = msg[1].asInteger.clip(0, nPages - 1), len = msg[2].asInteger.clip(256, loopFrames - xf - 128);
			var path = msg[3].asString;
			Routine.run({
				if (books[j].notNil) { books[j].free };
				books[j] = Buffer.alloc(context.server, len + 64, 1);
				context.server.sync;
				books[j].read(path, 0, len, 0);
				context.server.sync;
				lua.sendMsg('/filet/booked', j);
			}, clock: SystemClock);
		});

		this.addCommand("ping", "", {
			Synth.tail(grpL, \filet_ping, [\posBus, posBus, \out, bus]);
		});

		this.addCommand("listen", "i", { arg msg; ear.set(\run, msg[1].clip(0, 1)) });
		this.addCommand("mic", "i", { arg msg; micOn = msg[1] > 0; ear.set(\mic, msg[1].clip(0, 1)) });
		this.addCommand("micgain", "f", { arg msg; ear.set(\micgain, msg[1].clip(0, 16)) });
		this.addCommand("thresh", "f", { arg msg; ear.set(\thresh, msg[1].clip(0.01, 2)) });

		this.addCommand("note", "ifff", { arg msg;
			var v = msg[1].asInteger.clip(0, 2);
			Synth.tail(grpD, [\filet_d_marimba, \filet_d_bass, \filet_d_reed][v], [\freq, msg[2].clip(20, 5000),
				\vel, msg[3].clip(0, 1.5), \dur, msg[4].clip(0.02, 4), \pan, [0.15, -0.1, -0.2][v],
				\out, demoBus, \room, bus, \hear, demoLevel]);
		});
		this.addCommand("demo_level", "f", { arg msg; demoLevel = msg[1].clip(0, 2) });

		this.addCommand("fx", "sf", { arg msg;
			var k = msg[1].asSymbol;
			if ([\room, \damp, \bass, \treble, \comp, \trim].includes(k)) { master.set(k, msg[2]) };
		});
		this.addCommand("space", "f", { arg msg; master.set(\space, msg[1].clip(0, 1)) });
		this.addCommand("level", "f", { arg msg; master.set(\level, msg[1].clip(0, 2)) });
	}

	// a take from the microphone, up to the demo's level: its peak measured
	// on the server, then the whole buffer scaled there (b_gen normalize).
	// Called from a Routine; answers the gain.
	raise { arg buf, from, n;
		var id = UniqueID.next, peak, t0 = Main.elapsedTime, f, g = 1;
		f = OSCFunc({ arg msg; if (msg[3].asInteger == id) { peak = msg[4] } }, '/filet/peak');
		Synth.tail(grpL, \filet_peak, [\buf, buf, \from, from, \n, n, \id, id]);
		while { peak.isNil and: { Main.elapsedTime - t0 < 3 } } { 0.01.wait };
		f.free;
		if (peak.notNil and: { peak > 1e-6 }) {
			g = (takeLevel / peak).clip(1, maxLift);
			if (g > 1.06) { buf.normalize(peak * g); context.server.sync } { g = 1 };
		};
		^g
	}

	free {
		if (osc.notNil) { osc.do(_.free); osc = nil };
		if (master.notNil) { master.free; master = nil };
		if (ear.notNil) { ear.free; ear = nil };
		[grpL, grpC, grpD].do({ arg g; if (g.notNil) { g.free } });
		grpL = nil; grpC = nil; grpD = nil; clockNode = nil;
		[bus, sendBus, demoBus, posBus, phaseBus, countBus].do({ arg b; if (b.notNil) { b.free } });
		if (ring.notNil) { ring.free; ring = nil };
		if (loops.notNil) { loops.do({ arg b; if (b.notNil) { b.free } }); loops = nil };
		if (books.notNil) { books.do({ arg b; if (b.notNil) { b.free } }); books = nil };
	}
}
