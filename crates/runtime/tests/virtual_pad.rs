//! End-to-end input test with a virtual gamepad. Needs write access to
//! /dev/uinput, so it is opt-in: `cargo test -p dronesim-runtime -- --ignored`
#![cfg(target_os = "linux")]

use std::sync::Arc;
use std::thread::sleep;
use std::time::{Duration, Instant};

use dronesim_core::glam::Vec3;
use dronesim_core::Sim;
use dronesim_runtime::{spawn_device_reader, InputHub, Runtime};
use evdev::uinput::VirtualDevice;
use evdev::{
    AbsInfo, AbsoluteAxisCode as Abs, AttributeSet, EventType, InputEvent, KeyCode, UinputAbsSetup,
};

fn abs(code: Abs, value: i32) -> InputEvent {
    InputEvent::new(EventType::ABSOLUTE.0, code.0, value)
}

fn key(code: KeyCode, value: i32) -> InputEvent {
    InputEvent::new(EventType::KEY.0, code.0, value)
}

#[test]
#[ignore = "needs /dev/uinput"]
fn gamepad_arms_and_flies() {
    let mut keys = AttributeSet::<KeyCode>::new();
    keys.insert(KeyCode::BTN_SOUTH);
    keys.insert(KeyCode::BTN_EAST);
    let mut builder = VirtualDevice::builder()
        .unwrap()
        .name("dronesim test pad")
        .with_keys(&keys)
        .unwrap();
    for code in [Abs::ABS_X, Abs::ABS_Y, Abs::ABS_RX, Abs::ABS_RY] {
        let setup = UinputAbsSetup::new(code, AbsInfo::new(0, -32768, 32767, 0, 0, 0));
        builder = builder.with_absolute_axis(&setup).unwrap();
    }
    let mut pad = builder.build().unwrap();

    let hub = Arc::new(InputHub::default());
    spawn_device_reader(&hub);
    let rt = Runtime::start(Sim::default(), hub.clone(), Vec3::ZERO, 0.0);

    let until = Instant::now() + Duration::from_secs(5);
    while hub.device().is_none() {
        assert!(Instant::now() < until, "virtual pad was never picked up");
        sleep(Duration::from_millis(50));
    }
    assert_eq!(hub.device().as_deref(), Some("dronesim test pad"));

    // Centred left stick is 50 % throttle: the arm switch must not arm yet.
    pad.emit(&[key(KeyCode::BTN_SOUTH, 1), key(KeyCode::BTN_SOUTH, 0)])
        .unwrap();
    sleep(Duration::from_millis(50));
    assert!(!rt.snapshot().armed);

    // Stick down: arms. Measure how long a stick move takes to reach the sim.
    pad.emit(&[abs(Abs::ABS_Y, 32767)]).unwrap();
    sleep(Duration::from_millis(50));
    assert!(rt.snapshot().armed);

    let sent = Instant::now();
    pad.emit(&[abs(Abs::ABS_Y, -32768)]).unwrap();
    while rt.snapshot().input.throttle < 0.99 {
        assert!(
            sent.elapsed() < Duration::from_millis(100),
            "input never arrived"
        );
        std::hint::spin_loop();
    }
    let latency = sent.elapsed();
    println!("stick event -> sim step: {latency:?}");
    assert!(latency < Duration::from_millis(5));

    sleep(Duration::from_millis(500));
    assert!(rt.snapshot().state.position.y > 1.0);

    // B resets and disarms.
    pad.emit(&[key(KeyCode::BTN_EAST, 1), key(KeyCode::BTN_EAST, 0)])
        .unwrap();
    sleep(Duration::from_millis(50));
    let s = rt.snapshot();
    assert!(!s.armed && s.state.position.y < 0.1);
}
