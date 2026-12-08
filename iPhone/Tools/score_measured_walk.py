#!/usr/bin/env python3
"""Compare pocket-motion estimates with the marked stops in Animate's measured walk."""

import argparse
import json
import math
import statistics
from pathlib import Path


# Coordinates are metres, with +x right and +y forward from the initial stance.
CHECKPOINTS = (
    ("A after head turns", 12.5, (0.0, 0.0)),
    ("B after first leg", 22.0, (0.0, 1.5)),
    ("C after right turn", 32.0, (1.0, 1.5)),
    ("B on return", 42.0, (0.0, 1.5)),
    ("A on return", 52.0, (0.0, 0.0)),
)
GRAVITY = 9.80665


def in_reference_frame(record, vector):
    # Core Motion's attitude matrix maps reference axes into device axes.
    matrix = record["rotationMatrixRowMajor"]
    return tuple(sum(matrix[3 * row + column] * vector[row] for row in range(3))
                 for column in range(3))


def wrapped(angle):
    return math.atan2(math.sin(angle), math.cos(angle))


def heading_reference(samples):
    still = [record["rotationMatrixRowMajor"] for t, record in samples if 4.5 <= t <= 5.5]
    if len(still) < 8:
        raise ValueError("The standing calibration window has too few motion samples.")
    axes = [(statistics.mean(m[3 * i] for m in still),
             statistics.mean(m[3 * i + 1] for m in still)) for i in range(3)]
    axis = max(range(3), key=lambda i: math.hypot(*axes[i]))
    return axis, math.atan2(axes[axis][1], axes[axis][0])


def relative_heading(record, reference):
    axis, initial = reference
    matrix = record["rotationMatrixRowMajor"]
    x, y = matrix[3 * axis:3 * axis + 2]
    if math.hypot(x, y) < 0.2:
        raise ValueError("A device axis tilted too far to estimate heading reliably.")
    return wrapped(math.atan2(y, x) - initial)


def detect_steps(samples, reference):
    vertical = [in_reference_frame(r, r["userAccelerationG"])[2] for _, r in samples]
    still = [a for (t, _), a in zip(samples, vertical) if 4.5 <= t <= 5.5]
    bias = statistics.median(still)
    noise = statistics.median(abs(a - bias) for a in still)
    threshold = max(0.075, 6 * noise)
    smooth = [statistics.mean(vertical[max(0, i - 2):i + 3]) - bias for i in range(len(samples))]
    peaks = []
    for index in range(1, len(smooth) - 1):
        t, _ = samples[index]
        amplitude = smooth[index]
        if t < 5.5 or amplitude < threshold or not (smooth[index - 1] < amplitude >= smooth[index + 1]):
            continue
        if peaks and t - samples[peaks[-1]][0] < 0.30:
            if amplitude > smooth[peaks[-1]]:
                peaks[-1] = index
        else:
            peaks.append(index)
    return [(samples[i][0], relative_heading(samples[i][1], reference)) for i in peaks]


def step_position(steps, checkpoint, stride):
    headings = [heading for t, heading in steps if t <= checkpoint]
    return (-stride * sum(math.sin(a) for a in headings),
            stride * sum(math.cos(a) for a in headings))


def zero_velocity_displacement(samples, start, end):
    segment = [r for t, r in samples if start <= t <= end]
    if len(segment) < 8:
        raise ValueError("A walking segment has too few motion samples.")
    accelerations = [in_reference_frame(r, r["userAccelerationG"]) for r in segment]
    position = [0.0, 0.0]
    velocity = [0.0, 0.0]
    for index in range(1, len(segment)):
        dt = segment[index]["sampleTime"] - segment[index - 1]["sampleTime"]
        if not 0 < dt <= 0.2:
            raise ValueError("A phone-motion timestamp gap prevents acceleration integration.")
        for axis in range(2):
            acceleration = GRAVITY * (accelerations[index - 1][axis] + accelerations[index][axis]) / 2
            position[axis] += (velocity[axis] + acceleration * dt / 2) * dt
            velocity[axis] += acceleration * dt
    duration = segment[-1]["sampleTime"] - segment[0]["sampleTime"]
    # Subtract a constant acceleration bias that would make final velocity zero.
    return tuple(p - v * duration / 2 for p, v in zip(position, velocity))


def corrected_positions(samples):
    times = [point[1] for point in CHECKPOINTS]
    legs = [zero_velocity_displacement(samples, start, end) for start, end in zip(times, times[1:])]
    length = math.hypot(*legs[0])
    if length < 0.1:
        raise ValueError("First-leg acceleration displacement is too small to align the reference.")
    forward_x, forward_y = (value / length for value in legs[0])
    positions = [(0.0, 0.0)]
    for dx, dy in legs:
        right, forward = positions[-1]
        positions.append((right + forward_y * dx - forward_x * dy,
                          forward + forward_x * dx + forward_y * dy))
    return positions


def is_still(phone, centre):
    window = [record for t, record in phone if abs(t - centre) <= 0.4]
    if len(window) < 8:
        return False
    acceleration = statistics.median(math.hypot(*r["userAccelerationG"]) for r in window)
    rotation = statistics.median(math.hypot(*r["rotationRateRadiansPerSecond"]) for r in window)
    return acceleration <= 0.08 and rotation <= 0.25


def find_stops(phone):
    """Use the first still moment at or after each scheduled stop (within 3 s).

    The prompts are a fixed recording, so the walker can settle slightly after the scheduled time.
    (3 Dec 2026: the final stop at A came about 0.5 s late.) Stops are found from stillness, but the
    search starts at the scheduled time, so a stop is never taken from before the prompt asked for it.
    """
    stops = []
    for label, scheduled, target in CHECKPOINTS:
        found = next((scheduled + k / 10 for k in range(0, 31) if is_still(phone, scheduled + k / 10)), None)
        if found is None:
            raise ValueError(f"The phone did not come to rest within 3 s of the scheduled stop at {label}.")
        if found > scheduled:
            print(f"{label}: settled {found - scheduled:.1f} s after the scheduled {scheduled:.1f} s")
        stops.append((label, found, target))
    return tuple(stops)


def score(data):
    global CHECKPOINTS
    if data["mode"] != "measuredWalk" or data["outcome"] != "Completed":
        raise ValueError("A completed Measured walk export is required.")
    origin = next(event["uptime"] for event in data["events"]
                  if event["name"].startswith("measured walk prompts started;"))
    streams = {
        stream: [(r["deliveredUptime"] - origin, r) for r in data["records"] if r["stream"] == stream]
        for stream in ("phone", "headphones")
    }
    for name, samples in streams.items():
        if not samples or samples[-1][0] < CHECKPOINTS[-1][1]:
            raise ValueError(f"{name} motion does not cover the final stop.")
        gravity = [in_reference_frame(r, r["gravityG"]) for _, r in samples]
        if statistics.median(math.sqrt(x*x + y*y + (z+1)**2) for x, y, z in gravity) > 0.05:
            raise ValueError(f"{name} gravity does not match the expected attitude convention.")
        reference = heading_reference(samples)
        headings = [relative_heading(r, reference) for t, r in samples if 6 <= t <= 12.5]
        if headings:
            print(f"{name} heading span during head turns: {math.degrees(max(headings)-min(headings)):.1f}°")

    phone = streams["phone"]
    CHECKPOINTS = find_stops(phone)
    steps = detect_steps(phone, heading_reference(phone))
    first_leg_steps = sum(14 <= t <= CHECKPOINTS[1][1] for t, _ in steps)
    calibrated_stride = 1.5 / first_leg_steps if first_leg_steps else None
    if calibrated_stride is not None and 0.25 <= calibrated_stride <= 1.0:
        print(f"First-leg step calibration: {first_leg_steps} steps, {calibrated_stride:.2f} m per step")
    else:
        print(f"First-leg step calibration unavailable ({first_leg_steps} detected steps).")
        calibrated_stride = None

    estimators = {
        "Step and heading with a fixed 0.60 m stride": [step_position(steps, t, 0.60) for _, t, _ in CHECKPOINTS]
    }
    if calibrated_stride is not None:
        estimators["Step and heading with first-leg calibration"] = [
            step_position(steps, t, calibrated_stride) for _, t, _ in CHECKPOINTS
        ]
    try:
        estimators["Offline acceleration integration with zero velocity at each stop"] = corrected_positions(phone)
    except ValueError as error:
        print(f"Offline acceleration integration unavailable: {error}")
    print("The calibration leg supplies stride or alignment. C and the return stops are held out.")
    bound = calibrated_stride or 0.60
    print(f"Stride-quantization bound: one miscounted step moves a stop by {bound:.2f} m; errors near that size are expected.")
    print("The app's causal tracker is checked separately by Tests/PocketReplayChecks.swift (run by verify.sh).")
    for name, positions in estimators.items():
        print(f"\n{name}")
        for (label, _, target), position in zip(CHECKPOINTS, positions):
            x, y = position
            print(f"  {label:22}  ({x:+.2f}, {y:+.2f}) m   error {math.dist(position, target):.2f} m")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("export", type=Path)
    args = parser.parse_args()
    try:
        score(json.loads(args.export.read_text()))
    except (OSError, ValueError, KeyError, StopIteration) as error:
        parser.exit(1, f"Cannot score this export: {error}\n")


if __name__ == "__main__":
    main()
