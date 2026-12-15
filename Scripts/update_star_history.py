#!/usr/bin/env python3
"""Refresh the README's local star badge and chart from GitHub.

Run this script with an authenticated GitHub CLI, or use --count N after
checking the repository's Stargazers page. Keep one observation per UTC day.
Only the date and total are recorded. Review and commit the changes in docs/.
"""

import argparse
import csv
from datetime import date, datetime, timezone
from pathlib import Path
import subprocess


DOCS = Path(__file__).resolve().parents[1] / "docs"
DATA = DOCS / "star-history.csv"
STAR = "M12 2l3.1 6.4 7.1 1-5.1 5 1.2 7.1L12 18.2l-6.3 3.3 1.2-7.1-5.1-5 7.1-1z"


def badge(count):
    value = f"{count:,}"
    width = 72 + 8 * len(value)
    return f'''<svg xmlns="http://www.w3.org/2000/svg" width="{width}" height="22" viewBox="0 0 {width} 22" role="img" aria-labelledby="title">
  <title id="title">GitHub Stars {value}</title>
  <rect width="{width}" height="22" fill="#f5bd48"/>
  <rect width="58" height="22" fill="#4c5159"/>
  <path d="{STAR}" fill="#fff" transform="translate(5 4) scale(.58)"/>
  <g font-family="Verdana,DejaVu Sans,sans-serif" font-size="11" text-anchor="middle">
    <text x="36.5" y="15" fill="#fff">Stars</text>
    <text x="{(width + 58) / 2:g}" y="15" fill="#302308">{value}</text>
  </g>
</svg>
'''


def chart(samples, mobile=False):
    start, end = min(samples), max(samples)
    latest = f"{samples[end]:,}"
    step = max(1, (max(samples.values()) + 1) // 2)
    days = (end - start).days
    if mobile:
        width, height, left, right, top = 400, 218, 84, 340, 78
        value = f'x="376" y="48" text-anchor="end" font-size="{min(36, 264 // len(latest))}"'
    else:
        width, height, left, right, top = 760, 168, 276, 690, 28
        value = f'x="30" y="120" font-size="{min(54, 264 // len(latest))}"'
    points = []
    for day, total in sorted(samples.items()):
        fraction = (day - start).days / days if days else 0.5
        x = left + (right - left) * fraction
        y = 88 - 44 * total / step
        points.append((x, y))
    last_x, last_y = points[-1]
    # Don't extend the line into dates for which we have no observations.
    curve = ""
    labels = f'<text x="{last_x:.1f}" y="121">{end}</text>'
    if days:
        coords = " ".join(f"{x:.1f},{y:.1f}" for x, y in points)
        curve = f'<polyline points="{coords}" fill="none" stroke="#46daca" stroke-width="3" stroke-linejoin="round"/>'
        labels = f'<text x="{left}" y="121">{start}</text><text x="{right}" y="121">{end}</text>'
    divider = "" if mobile else '<path d="M205 26v116" stroke="#365063"/>'
    grid = "".join(f"M{left - 8} {y}H{right + 8}" for y in (0, 44, 88))
    ticks = "".join(f'<text x="{left - 20}" y="{93 - i * 44}">{i * step}</text>' for i in range(3))
    return f'''<svg xmlns="http://www.w3.org/2000/svg" width="{width}" height="{height}" viewBox="0 0 {width} {height}" role="img" aria-labelledby="title">
  <title id="title">Star History · {latest} GitHub stars · {end} UTC</title>
  <defs>
    <linearGradient id="bg">
      <stop stop-color="#102c41"/><stop offset="1" stop-color="#0a1628"/>
    </linearGradient>
  </defs>
  <rect width="{width}" height="{height}" rx="12" fill="url(#bg)"/>
  <g font-family="-apple-system,BlinkMacSystemFont,Segoe UI,sans-serif">
    <path d="{STAR}" fill="#f5bd48" transform="translate(28 30)"/>
    <text x="61" y="48" font-size="17" font-weight="600" fill="#d7e4f5">GitHub Stars</text>
    <text {value} font-weight="700" fill="#fff">{latest}</text>
    {divider}<g transform="translate(0 {top})">
      <path d="{grid}" stroke="#496175" stroke-dasharray="4 5"/>
      <g text-anchor="end" font-size="14" fill="#aec1d2">{ticks}</g>
      {curve}<circle cx="{last_x:.1f}" cy="{last_y:.1f}" r="12" fill="#46daca" opacity=".18"/>
      <circle cx="{last_x:.1f}" cy="{last_y:.1f}" r="5" fill="#46daca" stroke="#cffaf7" stroke-width="2"/>
      <g text-anchor="middle" font-size="16" fill="#d3e2ef">{labels}</g>
    </g>
  </g>
</svg>
'''


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    modes = parser.add_mutually_exclusive_group()
    modes.add_argument("--count", type=int, help="GitHub star count verified manually")
    modes.add_argument("--render", action="store_true", help="Redraw from the CSV offline")
    args = parser.parse_args()
    with DATA.open(newline="") as file:
        rows = csv.DictReader(file)
        samples = {date.fromisoformat(row["date_utc"]): int(row["stars"]) for row in rows}
    if not args.render:
        count = args.count
        if count is None:
            try:
                count = int(subprocess.check_output(
                    ["gh", "api", "repos/{owner}/{repo}", "--jq", ".stargazers_count"],
                    cwd=DOCS.parent, text=True,
                ))
            except (OSError, subprocess.CalledProcessError, ValueError):
                parser.error("Cannot get the star count. Check gh authentication or use --count.")
        samples[datetime.now(timezone.utc).date()] = count
    if not samples or min(samples.values()) < 0:
        parser.error("Expected at least one observation and nonnegative star counts.")
    if not args.render:
        with DATA.open("w", newline="") as file:
            writer = csv.writer(file, lineterminator="\n")
            writer.writerow(["date_utc", "stars"])
            writer.writerows(sorted(samples.items()))
    (DOCS / "images/badge-stars.svg").write_text(badge(samples[max(samples)]))
    (DOCS / "images/star-history.svg").write_text(chart(samples))
    (DOCS / "images/star-history-mobile.svg").write_text(chart(samples, mobile=True))


if __name__ == "__main__":
    main()
