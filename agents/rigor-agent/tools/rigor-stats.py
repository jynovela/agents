#!/usr/bin/env python3
"""Sample-size and uncertainty numbers for AI experiment plans.

Rigor-Agent and the experiment-plan skill call this so no model does the
arithmetic. Python 3.9, standard library only. Every command prints one
result line last, starting with "RESULT:".

Commands:
  winrate-n    --target P [--base 0.5] [--alpha 0.05] [--power 0.8]
               Pairs needed so a paired win rate of P can be told from BASE.
  winrate-mde  --n N [--base 0.5] [--alpha 0.05] [--power 0.8]
               Smallest win rate N pairs can tell from BASE.
  winrate-ci   --wins W --losses L [--ties T] [--level 0.95]
               Wilson interval for the win rate, ties left out.
  mean-n       --sd-diff S --delta D [--alpha 0.05] [--power 0.8]
               Items needed to detect a mean paired difference D, when the
               per-item differences have standard deviation S.
  mean-ci      --file F [--level 0.95] [--reps 2000] [--seed 1]
               Bootstrap interval for the mean of the per-item differences
               in F, one number per line.
  kappa        --file F
               Cohen's kappa for two raters. F has one item per line, the
               two labels separated by a comma.

Sources: Miller 2024, Adding error bars to evals
(https://arxiv.org/abs/2411.00640), and Thakur et al. 2024, Judging the
judges (https://arxiv.org/abs/2406.12624).
"""
import argparse
import math
import random
import sys
from statistics import NormalDist, mean

Z = NormalDist()


def z_two_sided(alpha):
    return Z.inv_cdf(1 - alpha / 2)


def winrate_n(target, base, alpha, power):
    """Pairs for a one-sample test of a proportion, normal approximation."""
    if not 0 < base < 1 or not 0 < target < 1 or target == base:
        raise ValueError("--target and --base must be between 0 and 1 and differ")
    za, zb = z_two_sided(alpha), Z.inv_cdf(power)
    num = za * math.sqrt(base * (1 - base)) + zb * math.sqrt(target * (1 - target))
    return math.ceil((num / (target - base)) ** 2)


def winrate_mde(n, base, alpha, power):
    """Smallest target above base that n pairs can detect."""
    if n < 1:
        raise ValueError("--n must be at least 1")
    lo, hi = base, 1.0
    if winrate_n(hi - 1e-9, base, alpha, power) > n:
        return None
    for _ in range(60):
        mid = (lo + hi) / 2
        if winrate_n(mid, base, alpha, power) <= n:
            hi = mid
        else:
            lo = mid
    return hi


def wilson(wins, total, level):
    if total == 0:
        raise ValueError("no wins or losses to count")
    z = z_two_sided(1 - level)
    p = wins / total
    centre = (p + z * z / (2 * total)) / (1 + z * z / total)
    half = z * math.sqrt(p * (1 - p) / total + z * z / (4 * total * total)) / (1 + z * z / total)
    return p, max(0.0, centre - half), min(1.0, centre + half)


def mean_n(sd, delta, alpha, power):
    if sd <= 0 or delta <= 0:
        raise ValueError("--sd-diff and --delta must be above 0")
    return math.ceil(((z_two_sided(alpha) + Z.inv_cdf(power)) * sd / delta) ** 2)


def bootstrap_ci(values, level, reps, seed):
    if len(values) < 2:
        raise ValueError("need at least 2 values")
    rng = random.Random(seed)
    n = len(values)
    means = sorted(mean(rng.choice(values) for _ in range(n)) for _ in range(reps))
    lo = means[int((1 - level) / 2 * reps)]
    hi = means[min(reps - 1, int((1 + level) / 2 * reps))]
    return mean(values), lo, hi


def kappa(pairs):
    if not pairs:
        raise ValueError("no rated items")
    n = len(pairs)
    labels = sorted({a for a, _ in pairs} | {b for _, b in pairs})
    agree = sum(1 for a, b in pairs if a == b) / n
    expected = sum(
        (sum(1 for a, _ in pairs if a == lab) / n) * (sum(1 for _, b in pairs if b == lab) / n)
        for lab in labels
    )
    if expected == 1:
        return agree, None
    return agree, (agree - expected) / (1 - expected)


def read_lines(path):
    with open(path, encoding="utf-8") as fh:
        return [line.strip() for line in fh if line.strip() and not line.startswith("#")]


def main(argv):
    ap = argparse.ArgumentParser(description="Sample-size and uncertainty numbers for experiment plans.")
    sub = ap.add_subparsers(dest="cmd", required=True)

    def common(p):
        p.add_argument("--alpha", type=float, default=0.05)
        p.add_argument("--power", type=float, default=0.8)

    p = sub.add_parser("winrate-n")
    p.add_argument("--target", type=float, required=True)
    p.add_argument("--base", type=float, default=0.5)
    common(p)
    p = sub.add_parser("winrate-mde")
    p.add_argument("--n", type=int, required=True)
    p.add_argument("--base", type=float, default=0.5)
    common(p)
    p = sub.add_parser("winrate-ci")
    p.add_argument("--wins", type=int, required=True)
    p.add_argument("--losses", type=int, required=True)
    p.add_argument("--ties", type=int, default=0)
    p.add_argument("--level", type=float, default=0.95)
    p = sub.add_parser("mean-n")
    p.add_argument("--sd-diff", type=float, required=True)
    p.add_argument("--delta", type=float, required=True)
    common(p)
    p = sub.add_parser("mean-ci")
    p.add_argument("--file", required=True)
    p.add_argument("--level", type=float, default=0.95)
    p.add_argument("--reps", type=int, default=2000)
    p.add_argument("--seed", type=int, default=1)
    p = sub.add_parser("kappa")
    p.add_argument("--file", required=True)
    a = ap.parse_args(argv)

    try:
        if a.cmd == "winrate-n":
            n = winrate_n(a.target, a.base, a.alpha, a.power)
            print(f"RESULT: {n} pairs to tell a win rate of {a.target:.2f} from {a.base:.2f} "
                  f"(alpha {a.alpha}, power {a.power})")
        elif a.cmd == "winrate-mde":
            m = winrate_mde(a.n, a.base, a.alpha, a.power)
            if m is None:
                print(f"RESULT: {a.n} pairs can't tell any win rate from {a.base:.2f} "
                      f"(alpha {a.alpha}, power {a.power})")
            else:
                print(f"RESULT: {a.n} pairs can tell a win rate of {m:.2f} or more from {a.base:.2f} "
                      f"(alpha {a.alpha}, power {a.power})")
        elif a.cmd == "winrate-ci":
            p, lo, hi = wilson(a.wins, a.wins + a.losses, a.level)
            print(f"RESULT: win rate {p:.2f}, {int(a.level * 100)} percent interval {lo:.2f} to {hi:.2f} "
                  f"({a.wins} wins, {a.losses} losses, {a.ties} ties left out)")
        elif a.cmd == "mean-n":
            n = mean_n(a.sd_diff, a.delta, a.alpha, a.power)
            print(f"RESULT: {n} items to detect a mean difference of {a.delta} "
                  f"when differences have standard deviation {a.sd_diff} (alpha {a.alpha}, power {a.power})")
        elif a.cmd == "mean-ci":
            vals = [float(x) for x in read_lines(a.file)]
            m, lo, hi = bootstrap_ci(vals, a.level, a.reps, a.seed)
            print(f"RESULT: mean difference {m:.4g}, {int(a.level * 100)} percent bootstrap interval "
                  f"{lo:.4g} to {hi:.4g} ({len(vals)} items)")
        elif a.cmd == "kappa":
            pairs = []
            for line in read_lines(a.file):
                parts = [x.strip() for x in line.split(",")]
                if len(parts) != 2:
                    raise ValueError(f"expected two labels separated by a comma: {line[:40]}")
                pairs.append((parts[0], parts[1]))
            agree, k = kappa(pairs)
            ks = "undefined (one label only)" if k is None else f"{k:.2f}"
            print(f"RESULT: kappa {ks}, percent agreement {agree * 100:.0f} ({len(pairs)} items)")
    except (ValueError, OSError) as e:
        print(f"ERROR: {e}", file=sys.stderr)
        return 2
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
