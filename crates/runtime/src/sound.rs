//! The sound of the four props, synthesised from their speeds.
//!
//! Each rotor is a set of tones locked to its own rotation: the blade-pass
//! frequency (turns per second times the number of blades) with a few
//! harmonics, and a faint motor whine. On top comes air noise that pulses
//! as the blades pass. Because every rotor has its own pitch, the four beat
//! against each other whenever the flight controller is working, which is
//! most of what a quad sounds like.
//!
//! This is a plausible sound, not a recording or an acoustic model.

use std::f32::consts::TAU;

/// Relative level of the blade-pass tone and its harmonics.
const HARMONICS: [f32; 4] = [1.0, 0.55, 0.3, 0.15];
/// Level of the motor whine, relative to the blade-pass tone.
const MOTOR_LEVEL: f32 = 0.12;
/// Level of the air noise, relative to the blade-pass tone.
const NOISE_LEVEL: f32 = 0.9;
/// How loudness grows with rotor speed (as a power of speed / top speed).
const LOUDNESS_POWER: f32 = 1.7;
/// Output level of one rotor at top speed, before the final limiter.
const ROTOR_LEVEL: f32 = 0.16;
/// Share of a rotor's sound that reaches the ear on the far side.
const FAR_EAR: f32 = 0.55;

/// Synthesiser for the prop sound. Feed it rotor speeds as often as they are
/// known and ask it for stereo samples as the audio device wants them.
pub struct PropSound {
    sample_rate: f32,
    /// Rotor speed (rad/s) at which the sound is at full level.
    top_speed: f32,
    blades: f32,
    /// What the motor whine is a multiple of: its pole pairs.
    pole_pairs: f32,
    /// Speed each rotor had at the end of the last buffer, rad/s.
    speed: [f32; 4],
    /// Rotation of each rotor, in turns (kept within 0..1).
    turn: [f32; 4],
    rng: u32,
    /// State of the noise filters, per rotor: (low-pass, previous input).
    noise: [(f32, f32); 4],
}

impl PropSound {
    /// `top_speed` is the rotor speed (rad/s) at full throttle.
    pub fn new(sample_rate: f32, top_speed: f32) -> Self {
        Self {
            sample_rate,
            top_speed: top_speed.max(1.0),
            blades: 3.0,
            pole_pairs: 7.0,
            speed: [0.0; 4],
            // Start the rotors out of step so they don't add up to one tone.
            turn: [0.0, 0.31, 0.57, 0.83],
            rng: 0x9E37_79B9,
            noise: [(0.0, 0.0); 4],
        }
    }

    fn white(&mut self) -> f32 {
        // xorshift32
        self.rng ^= self.rng << 13;
        self.rng ^= self.rng >> 17;
        self.rng ^= self.rng << 5;
        (self.rng >> 8) as f32 / 8_388_608.0 - 1.0
    }

    /// Write the next `out.len()` stereo samples (left, right), with the
    /// rotors moving smoothly from their last speeds to `rotor_speed`
    /// (rad/s, in Betaflight order: rear right, front right, rear left,
    /// front left) over the length of the buffer.
    pub fn render(&mut self, rotor_speed: [f32; 4], out: &mut [(f32, f32)]) {
        let n = out.len();
        if n == 0 {
            return;
        }
        out.fill((0.0, 0.0));
        let nyquist = 0.45 * self.sample_rate;
        for r in 0..4 {
            let from = self.speed[r];
            let to = rotor_speed[r].abs();
            self.speed[r] = to;
            if from < 1.0 && to < 1.0 {
                continue;
            }
            // Rotors 0 and 1 are on the right.
            let (left, right) = if r < 2 { (FAR_EAR, 1.0) } else { (1.0, FAR_EAR) };
            let mut turn = self.turn[r];
            let (mut low, mut last) = self.noise[r];
            for (i, sample) in out.iter_mut().enumerate() {
                let speed = from + (to - from) * (i as f32 + 1.0) / n as f32;
                let turns_per_s = speed / TAU;
                turn += turns_per_s / self.sample_rate;
                turn -= turn.floor();
                let level = (speed / self.top_speed).min(1.3).powf(LOUDNESS_POWER);

                let blade_pass = turns_per_s * self.blades;
                let mut tone = 0.0;
                for (k, &amp) in HARMONICS.iter().enumerate() {
                    let harmonic = (k + 1) as f32;
                    if blade_pass * harmonic < nyquist {
                        tone += amp * (TAU * turn * self.blades * harmonic).sin();
                    }
                }
                if turns_per_s * self.pole_pairs * 2.0 < nyquist {
                    tone += MOTOR_LEVEL * (TAU * turn * self.pole_pairs * 2.0).sin();
                }

                // Air noise: white noise with the lows and the very highs
                // taken off, louder each time a blade goes by.
                let white = self.white();
                low += 0.35 * (white - low);
                let hiss = low - last;
                last = low;
                let chop = 0.6 + 0.4 * (TAU * turn * self.blades).sin();
                let s = ROTOR_LEVEL * level * (tone + NOISE_LEVEL * hiss * chop);
                sample.0 += left * s;
                sample.1 += right * s;
            }
            self.turn[r] = turn;
            self.noise[r] = (low, last);
        }
        // Gentle limiter: transparent at normal levels, never clips.
        for sample in out.iter_mut() {
            sample.0 = sample.0.tanh();
            sample.1 = sample.1.tanh();
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    const RATE: f32 = 48_000.0;
    const TOP: f32 = 3380.0;

    /// Strength of one frequency in the left channel (Goertzel).
    fn strength(samples: &[(f32, f32)], hz: f32) -> f32 {
        let k = 2.0 * (TAU * hz / RATE).cos();
        let (mut a, mut b) = (0.0f32, 0.0f32);
        for s in samples {
            let c = s.0 + k * a - b;
            b = a;
            a = c;
        }
        (a * a + b * b - k * a * b).max(0.0).sqrt() / samples.len() as f32
    }

    fn one_second(sound: &mut PropSound, speed: [f32; 4]) -> Vec<(f32, f32)> {
        let mut out = vec![(0.0, 0.0); RATE as usize];
        // In buffers of uneven size, as a frame loop would ask for them.
        let mut done = 0;
        for size in [480usize, 1003, 37, 800].iter().cycle() {
            let end = (done + size).min(out.len());
            sound.render(speed, &mut out[done..end]);
            done = end;
            if done == out.len() {
                break;
            }
        }
        out
    }

    #[test]
    fn silent_when_stopped() {
        let mut sound = PropSound::new(RATE, TOP);
        let out = one_second(&mut sound, [0.0; 4]);
        assert!(out.iter().all(|s| s.0 == 0.0 && s.1 == 0.0));
    }

    #[test]
    fn pitch_is_the_blade_pass_frequency_of_each_rotor() {
        let mut sound = PropSound::new(RATE, TOP);
        // 150, 160, 170 and 180 turns per second: 450 to 540 Hz with 3 blades.
        let speed = [150.0, 160.0, 170.0, 180.0].map(|t| t * TAU);
        one_second(&mut sound, speed); // settle from standstill
        let out = one_second(&mut sound, speed);
        for hz in [450.0, 480.0, 510.0, 540.0] {
            let on = strength(&out, hz);
            let off = strength(&out, hz + 15.0);
            assert!(on > 8.0 * off, "{hz} Hz: {on} vs {off} beside it");
        }
    }

    #[test]
    fn louder_when_faster_and_never_clips() {
        let rms = |out: &[(f32, f32)]| {
            (out.iter().map(|s| s.0 * s.0).sum::<f32>() / out.len() as f32).sqrt()
        };
        let mut sound = PropSound::new(RATE, TOP);
        one_second(&mut sound, [1050.0; 4]);
        let hover = one_second(&mut sound, [1050.0; 4]);
        one_second(&mut sound, [TOP; 4]);
        let full = one_second(&mut sound, [TOP; 4]);
        assert!(rms(&full) > 3.0 * rms(&hover));
        assert!(rms(&hover) > 0.01, "hover should be clearly audible");
        assert!(full.iter().all(|s| s.0.abs() < 1.0 && s.1.abs() < 1.0));
    }

    #[test]
    fn no_click_between_buffers() {
        let mut sound = PropSound::new(RATE, TOP);
        let mut speed = 800.0;
        let mut out = Vec::new();
        for _ in 0..200 {
            let mut buffer = [(0.0, 0.0); 240];
            speed += 9.0;
            sound.render([speed; 4], &mut buffer);
            out.extend_from_slice(&buffer);
        }
        // Tones only reach a few kHz: neighbouring samples stay close.
        let worst = out
            .windows(2)
            .map(|w| (w[1].0 - w[0].0).abs())
            .fold(0.0, f32::max);
        assert!(worst < 0.25, "jump of {worst} between samples");
    }
}
