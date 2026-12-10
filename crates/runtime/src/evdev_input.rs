//! Direct stick input on Linux: a thread blocked on the device's event node,
//! woken by the kernel the moment a USB report arrives.

use std::sync::{Arc, Weak};
use std::thread;
use std::time::Duration;

use evdev::{AbsoluteAxisCode as Abs, Device, EventSummary, KeyCode};

use crate::input::InputHub;

const GAMEPAD_DEADZONE: f32 = 0.05;
/// BTN_JOYSTICK up to (not including) BTN_DIGI: joystick and gamepad buttons.
const JOYSTICK_BUTTONS: std::ops::Range<u16> = 0x120..0x140;

pub fn spawn(hub: &Arc<InputHub>) {
    let hub = Arc::downgrade(hub);
    thread::Builder::new()
        .name("dronesim-input".into())
        .spawn(move || {
            // Stick reports should reach the sim without queueing behind other work.
            crate::sched::make_responsive();
            // Runs until the hub is gone, reconnecting across unplugs.
            while hub.strong_count() > 0 {
                match find_device() {
                    Some(device) => read(device, &hub),
                    None => thread::sleep(Duration::from_secs(1)),
                }
            }
        })
        .expect("spawn input thread");
}

/// How a device's axes map onto the four sticks.
#[derive(Clone, Copy, PartialEq)]
enum Layout {
    /// Two self-centring sticks, mode 2: left = throttle/yaw, right = pitch/roll.
    Gamepad,
    /// RC transmitter over USB: axes are channels in AETR order, channel 5 arms.
    Radio,
}

fn find_device() -> Option<Device> {
    evdev::enumerate().map(|(_, d)| d).find(|d| {
        let sticks = d
            .supported_absolute_axes()
            .is_some_and(|a| a.contains(Abs::ABS_X) && a.contains(Abs::ABS_Y));
        // Joystick/gamepad buttons tell real sticks apart from tablets and
        // touchpads, which also report ABS_X/ABS_Y.
        let buttons = d
            .supported_keys()
            .is_some_and(|k| k.iter().any(|k| JOYSTICK_BUTTONS.contains(&k.0)));
        sticks && buttons
    })
}

struct Axis {
    code: Abs,
    min: f32,
    span: f32,
    /// -1..1
    value: f32,
}

fn read(mut device: Device, hub: &Weak<InputHub>) {
    let name = device.name().unwrap_or("unknown device").to_owned();
    let layout = if device
        .supported_keys()
        .is_some_and(|k| k.contains(KeyCode::BTN_SOUTH))
    {
        Layout::Gamepad
    } else {
        Layout::Radio
    };

    // Axes in code order, which for a radio is channel order.
    let Ok(info) = device.get_absinfo() else {
        return;
    };
    let mut axes: Vec<Axis> = info
        .map(|(code, i)| {
            let (min, max) = (i.minimum() as f32, i.maximum() as f32);
            let span = (max - min).max(1.0);
            Axis {
                code,
                min,
                span,
                value: (i.value() as f32 - min) / span * 2.0 - 1.0,
            }
        })
        .collect();
    axes.sort_by_key(|a| a.code.0);

    match hub.upgrade() {
        Some(hub) => {
            hub.set_device(Some(name));
            publish(&hub, layout, &axes);
        }
        None => return,
    }

    loop {
        // Blocks until the kernel has a report for us.
        let events = device.fetch_events().map(|e| e.collect::<Vec<_>>());
        let Some(hub) = hub.upgrade() else { return };
        let Ok(events) = events else {
            hub.set_device(None);
            return;
        };
        for event in events {
            match event.destructure() {
                EventSummary::AbsoluteAxis(_, code, raw) => {
                    if let Some(a) = axes.iter_mut().find(|a| a.code == code) {
                        a.value = (raw as f32 - a.min) / a.span * 2.0 - 1.0;
                    }
                }
                EventSummary::Key(_, KeyCode::BTN_SOUTH, 1) if layout == Layout::Gamepad => {
                    hub.toggle_arm_switch()
                }
                EventSummary::Key(_, KeyCode::BTN_EAST, 1) if layout == Layout::Gamepad => {
                    hub.request_reset()
                }
                _ => {}
            }
        }
        publish(&hub, layout, &axes);
    }
}

fn publish(hub: &InputHub, layout: Layout, axes: &[Axis]) {
    let by_code = |code: Abs| {
        axes.iter()
            .find(|a| a.code == code)
            .map_or(0.0, |a| a.value)
    };
    let channel = |i: usize| axes.get(i).map_or(0.0, |a| a.value);
    match layout {
        Layout::Gamepad => hub.set_sticks(
            // Pushing a stick away reads negative. Throttle spans the whole
            // travel: bottom = 0, centre = 50 %, top = 100 %.
            (1.0 - by_code(Abs::ABS_Y)) * 0.5,
            deadzone(by_code(Abs::ABS_RX)),
            deadzone(-by_code(Abs::ABS_RY)),
            deadzone(by_code(Abs::ABS_X)),
        ),
        Layout::Radio => {
            hub.set_sticks((channel(2) + 1.0) * 0.5, channel(0), channel(1), channel(3));
            // Only meaningful if the radio has a fifth channel.
            if axes.len() > 4 {
                hub.set_arm_switch(channel(4) > 0.0);
            }
        }
    }
}

fn deadzone(v: f32) -> f32 {
    if v.abs() < GAMEPAD_DEADZONE {
        0.0
    } else {
        v.signum() * (v.abs() - GAMEPAD_DEADZONE) / (1.0 - GAMEPAD_DEADZONE)
    }
}
