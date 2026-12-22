"""Compare two macOS builds with fresh output and receipt directories per run."""
import argparse
import hashlib
import os
from pathlib import Path
import re
from statistics import median
import subprocess
import tempfile

CASES = {
    "color": "--mode color",
    "mono": "--mode mono",
    "highlight": "--mode highlight",
    "ev": "--mode highlight --ev 0.4",
    "lens": "--mode highlight --strength 40 --ev -0.3",
    "studio": "--mode highlight --watermark studio --body fp2 --paper silver",
    "batch": "--mode highlight",
}


def measure(app, case, images):
    binary = app / "Contents/MacOS/sigma-export"
    with tempfile.TemporaryDirectory() as directory:
        work = Path(directory)
        out = work / "out"
        result = subprocess.run(
            ["/usr/bin/time", "-l", binary, *CASES[case].split(),
             "--cache", work / "cache", "--output", out, "--", *images],
            env=dict(os.environ, LC_ALL="C"), capture_output=True, text=True,
        )
        files = sorted(out.glob("*.jpg"))
        if result.returncode or len(files) != len(images):
            raise RuntimeError(f"{case}: {result.stdout}\n{result.stderr}")
        seconds = re.search(r"([\d.]+)\s+real\b", result.stderr)
        rss = re.search(r"(\d+)\s+maximum resident set size", result.stderr)
        if not seconds or not rss:
            raise RuntimeError(result.stderr)
        hashes = {f.name: hashlib.sha256(f.read_bytes()).digest() for f in files}
        return float(seconds[1]), int(rss[1]) / 1048576, hashes


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("previous", type=Path)
    parser.add_argument("candidate", type=Path)
    parser.add_argument("photos", type=Path, nargs="+", help="Distinct camera HDR JPEGs")
    parser.add_argument("--rounds", type=int, default=5, help="Timed rounds after warmup")
    args = parser.parse_args()
    if args.rounds < 1 or not all(photo.is_file() for photo in args.photos):
        parser.error("Supply at least one round and valid JPEG file paths")
    apps = [args.previous.resolve(), args.candidate.resolve()]
    photos = [p.resolve() for p in args.photos]
    print("case        old s  new s  old MiB  new MiB   SHA-256")
    samples = {}
    reference = {}
    for index in range(args.rounds + 1):
        for case in CASES:
            if case == "batch" and len(photos) == 1:
                continue
            inputs = photos if case == "batch" else photos[:1]
            for version in ((0, 1) if index % 2 == 0 else (1, 0)):
                seconds, rss, hashes = measure(apps[version], case, inputs)
                if hashes != reference.setdefault(case, hashes):
                    raise SystemExit(f"{case}: output changed in round {index}")
                if index:
                    samples.setdefault(case, [[], []])[version].append((seconds, rss))
    for case, builds in samples.items():
        old, new = [[median(group) for group in zip(*runs)] for runs in builds]
        print(f"{case:10} {old[0]:6.2f} {new[0]:6.2f} {old[1]:8.1f} {new[1]:8.1f}   OK")


if __name__ == "__main__":
    main()
