//! Engine-independent FPV quadcopter flight model.
//!
//! Coordinates match Godot so no conversion is needed at the boundary:
//! right-handed, **X right, Y up, -Z forward**, metres, seconds, radians.
//! The body frame uses the same axes, with thrust along body +Y.

pub mod control;
pub mod dynamics;
pub mod fc;
pub mod params;
pub mod sensors;
pub mod sim;
pub mod world;

pub use control::{AxisGains, AxisRate, Controls, RateController, Rates};
pub use dynamics::{State, Surroundings};
pub use fc::{BuiltinFc, FcInput, FcLinkStats, FlightController};
pub use params::{DroneParams, MotorMount};
pub use sensors::{Reading, SensorNoise};
pub use sim::Sim;
pub use world::{Hit, World};

pub use glam;
