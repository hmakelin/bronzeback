#!/home/ardupilot/venv-ardupilot/bin/python

import argparse
import math
import sys
import time

from pymavlink import mavutil


def log(message: str) -> None:
    print(f"auto-takeoff: {message}", flush=True)


def status_text(message: object) -> None:
    if message.get_type() == "STATUSTEXT":
        text = str(message.text).rstrip("\x00")
        if text:
            log(f"ArduPilot: {text}")
    elif message.get_type() == "COMMAND_ACK":
        log(f"command {message.command} acknowledgement result={message.result}")


def retry_until(master: mavutil.mavfile, description: str, timeout: float, send, ready) -> None:
    deadline = time.monotonic() + timeout
    next_send = 0.0
    while time.monotonic() < deadline:
        now = time.monotonic()
        if now >= next_send:
            send()
            next_send = now + 2.0
        message = master.recv_match(blocking=True, timeout=min(1.0, deadline - now))
        if message is None:
            continue
        status_text(message)
        if ready(message):
            log(description)
            return
    raise TimeoutError(f"Timed out waiting for {description}")


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("--port", type=int, default=14553)
    parser.add_argument("--altitude", type=float, default=100.0)
    args = parser.parse_args()
    if not 1 <= args.port <= 65535:
        parser.error("--port must be between 1 and 65535")
    if not math.isfinite(args.altitude) or args.altitude <= 0:
        parser.error("--altitude must be a positive finite number")

    master = mavutil.mavlink_connection(
        f"udpin:0.0.0.0:{args.port}",
        source_system=254,
        source_component=mavutil.mavlink.MAV_COMP_ID_ONBOARD_COMPUTER,
    )
    log(f"waiting for SITL MAVLink on UDP {args.port}")
    deadline = time.monotonic() + 120
    heartbeat = None
    while time.monotonic() < deadline:
        candidate = master.recv_match(type="HEARTBEAT", blocking=True, timeout=1)
        if (
            candidate is not None
            and candidate.autopilot == mavutil.mavlink.MAV_AUTOPILOT_ARDUPILOTMEGA
        ):
            heartbeat = candidate
            break
    if heartbeat is None:
        raise TimeoutError("Timed out waiting for ArduPilot autopilot heartbeat")
    target_system = heartbeat.get_srcSystem()
    target_component = heartbeat.get_srcComponent()
    master.target_system = target_system
    master.target_component = target_component
    log(f"connected to system {target_system}, component {target_component}")

    def disable_motor_interlock() -> None:
        master.mav.param_set_send(
            target_system,
            target_component,
            b"RC7_OPTION",
            0,
            mavutil.mavlink.MAV_PARAM_TYPE_REAL32,
        )

    retry_until(
        master,
        "RC7 motor-interlock mapping disabled",
        30,
        disable_motor_interlock,
        lambda message: message.get_type() == "PARAM_VALUE"
        and str(message.param_id).rstrip("\x00") == "RC7_OPTION"
        and message.param_value == 0,
    )

    required_ekf_flags = (
        mavutil.mavlink.ESTIMATOR_ATTITUDE
        | mavutil.mavlink.ESTIMATOR_VELOCITY_HORIZ
        | mavutil.mavlink.ESTIMATOR_VELOCITY_VERT
        | mavutil.mavlink.ESTIMATOR_POS_HORIZ_ABS
        | mavutil.mavlink.ESTIMATOR_POS_VERT_ABS
    )
    retry_until(
        master,
        "EKF position estimate ready",
        180,
        lambda: None,
        lambda message: message.get_type() == "EKF_STATUS_REPORT"
        and message.flags & required_ekf_flags == required_ekf_flags,
    )

    guided_mode = master.mode_mapping().get("GUIDED")
    if guided_mode is None:
        raise RuntimeError("SITL does not advertise GUIDED mode")

    def set_guided() -> None:
        master.mav.set_mode_send(
            target_system,
            mavutil.mavlink.MAV_MODE_FLAG_CUSTOM_MODE_ENABLED,
            guided_mode,
        )

    retry_until(
        master,
        "GUIDED mode selected",
        60,
        set_guided,
        lambda message: message.get_type() == "HEARTBEAT"
        and message.custom_mode == guided_mode,
    )

    def arm() -> None:
        master.mav.command_long_send(
            target_system,
            target_component,
            mavutil.mavlink.MAV_CMD_COMPONENT_ARM_DISARM,
            0,
            1,
            0,
            0,
            0,
            0,
            0,
            0,
        )

    retry_until(
        master,
        "vehicle armed",
        120,
        arm,
        lambda message: message.get_type() == "HEARTBEAT"
        and bool(message.base_mode & mavutil.mavlink.MAV_MODE_FLAG_SAFETY_ARMED),
    )
    retry_until(
        master,
        "GUIDED mode confirmed after arming",
        30,
        set_guided,
        lambda message: message.get_type() == "HEARTBEAT"
        and message.custom_mode == guided_mode,
    )

    def takeoff() -> None:
        master.mav.command_long_send(
            target_system,
            target_component,
            mavutil.mavlink.MAV_CMD_NAV_TAKEOFF,
            0,
            0,
            0,
            0,
            0,
            0,
            0,
            args.altitude,
        )

    accepted = {
        mavutil.mavlink.MAV_RESULT_ACCEPTED,
        mavutil.mavlink.MAV_RESULT_IN_PROGRESS,
    }
    retry_until(
        master,
        f"takeoff to {args.altitude:g} m accepted",
        30,
        takeoff,
        lambda message: message.get_type() == "COMMAND_ACK"
        and message.command == mavutil.mavlink.MAV_CMD_NAV_TAKEOFF
        and message.result in accepted,
    )

    target_relative_altitude = max(1.0, args.altitude * 0.95) * 1000
    retry_until(
        master,
        f"reached at least {target_relative_altitude / 1000:g} m relative altitude",
        max(180.0, args.altitude * 4),
        lambda: None,
        lambda message: message.get_type() == "GLOBAL_POSITION_INT"
        and message.relative_alt >= target_relative_altitude,
    )
    return 0


if __name__ == "__main__":
    try:
        sys.exit(main())
    except (OSError, RuntimeError, TimeoutError) as error:
        log(str(error))
        sys.exit(1)
