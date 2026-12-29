#!/usr/bin/env python3
"""Measure a running TunePresence process on macOS without querying any player."""
import argparse
import json
import statistics
import subprocess
import time


def sample(pid):
    result = subprocess.run(
        ["ps", "-p", str(pid), "-o", "time=,rss=,lstart=,ucomm="],
        capture_output=True, text=True, env={"LC_ALL": "C", "PATH": "/usr/bin:/bin"}
    )
    fields = result.stdout.split()
    if result.returncode or len(fields) < 4 or fields[-1] != "TunePresence":
        raise SystemExit("The selected TunePresence process is no longer running.")
    seconds = 0.0
    for part in fields[0].split(":"):
        seconds = seconds * 60 + float(part)
    return time.monotonic(), seconds, int(fields[1]) / 1024, fields[2:-1]


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--pid", type=int, help="required if multiple instances are running")
    parser.add_argument("--seconds", type=int, default=120, help="observation time in seconds")
    args = parser.parse_args()
    if args.seconds < 1 or (args.pid is not None and args.pid < 1):
        parser.error("Duration and PID must be positive.")
    if args.pid is None:
        matches = subprocess.run(["pgrep", "-x", "TunePresence"], text=True, capture_output=True).stdout.split()
        if len(matches) != 1:
            parser.error("Start one copy of TunePresence or select a running instance with --pid.")
        args.pid = int(matches[0])

    start, initial_cpu, rss, identity = sample(args.pid)
    samples = [rss]
    end = now = start
    while now - start < args.seconds:
        end = min(end + 2, start + args.seconds)
        time.sleep(max(0, end - time.monotonic()))
        now, cpu, rss, process = sample(args.pid)
        if identity != process or cpu < initial_cpu:
            raise SystemExit("The process restarted. Run a fresh measurement.")
        samples.append(rss)
    print(json.dumps({
        "elapsed_seconds": round(now - start, 2),
        "cpu_percent_of_one_core": round(100 * (cpu - initial_cpu) / (now - start), 3),
        "rss_median_mib": round(statistics.median(samples), 2),
        "rss_max_mib": round(max(samples), 2),
        "samples": len(samples)
    }, indent=2))


if __name__ == "__main__":
    main()
