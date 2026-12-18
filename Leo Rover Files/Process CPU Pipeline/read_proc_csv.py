#!/usr/bin/env python3
"""read_proc_csv.py - Leo Rover `ps` logs (proc_*.csv) -> one .mat for plotRos2Procs.m

Usage
    python read_proc_csv.py <csv-or-folder> [...] [-o Workspace\\<exp>.mat]
                            [--merge-mem] [--all-procs]
                            [--include REGEX] [--exclude REGEX]

A folder expands to its proc_by_cpu_*.csv and proc_jetson_cpu_*.csv files.
Each CSV is one run. Rows are filtered to ROS2 processes and saved as:
    labels  {run}   run label, e.g. 'pi_20260812_133251'
    device  {run}   'pi' or 'jetson' (from the filename)
    files   {run}   source CSV filename
    ncoll   [run]   number of collections (snapshots) in the run
    timedata(run, dc)  seconds of day of collection dc (zero-padded)
    nodes   {node}  unique node names (sorted, case-insensitive)
    data    {run}   M x 6 [dc, cpu_s, pid, nodeIdx, pcpu, rss_kb]
    other   {run}   K x 4 [dc, cpu_s, pid, pcpu]  non-ROS rows (not 'ps')

Needs: pip install numpy scipy   (parsing uses only the csv module)
"""
import argparse
import csv
import datetime as dt
import os
import re
import sys

# numpy/scipy are only needed to build the arrays and write the .mat file;
# fail with a friendly message instead of a raw ImportError traceback.
try:
    import numpy as np
    from scipy.io import savemat
except ImportError:
    sys.exit("read_proc_csv: needs numpy and scipy. Run:  pip install numpy scipy")

# -------------------------------------------------------------- constants
# This script's folder: the default output is HERE\Workspace, whatever the
# terminal's current folder.
HERE = os.path.dirname(os.path.abspath(__file__))
# Columns every input CSV must have (the logger writes these from `ps`):
#   timestamp = when the snapshot was taken, pid = process id,
#   pcpu = ps %CPU (lifetime average), time = ps TIME (cumulative CPU),
#   comm = short command name, args = full command line.
REQUIRED = ["timestamp", "pid", "pcpu", "time", "comm", "args"]
# The YYYYMMDD_HHMMSS stamp embedded in log filenames, e.g. 20260812_133251.
STAMP = re.compile(r"(\d{8}_\d{6})")
# Files picked up when a *folder* is given: the CPU-sorted logs from the Pi
# (proc_by_cpu_*) and the Jetson (proc_jetson_cpu_*). The memory-sorted logs
# are only used via --merge-mem.
CPU_GLOBS = (re.compile(r"^proc_by_cpu_.*\.csv$", re.I),
             re.compile(r"^proc_jetson_cpu_.*\.csv$", re.I))


def stamp_of(path):
    # YYYYMMDD_HHMMSS stamp from a filename, else the name without extension.
    m = STAMP.search(os.path.basename(path))
    return m.group(1) if m else os.path.splitext(os.path.basename(path))[0]


def expand_inputs(items):
    # Command-line inputs (files and/or folders) -> sorted, de-duplicated CSV paths.
    files = []
    for item in items:
        if os.path.isdir(item):
            found = [os.path.join(item, f) for f in os.listdir(item)
                     if any(g.match(f) for g in CPU_GLOBS)]
            if not found:
                print(f"note: no proc_by_cpu_*.csv / proc_jetson_cpu_*.csv in {item}")
            files.extend(found)
        elif os.path.isfile(item):
            files.append(item)              # explicit file: used whatever its name
        else:
            sys.exit(f"read_proc_csv: not found: {item}")
    # set() drops a file given twice (or via file + folder); sorting by stamp
    # puts runs in chronological order, filename breaks ties (e.g. a Pi and a
    # Jetson log with the same stamp).
    files = sorted(set(os.path.abspath(f) for f in files),
                   key=lambda f: (stamp_of(f), os.path.basename(f)))
    if not files:
        sys.exit("read_proc_csv: no input CSV files.")
    return files


def parse_time(s):
    """ps TIME: integer seconds, or [DD-]HH:MM:SS (MM:SS also accepted)."""
    s = s.strip()
    days = 0
    # Optional "DD-" day prefix (ps adds it once a process passes 24 h CPU).
    if "-" in s:
        d, s = s.split("-", 1)
        days = int(d)
    if ":" in s:
        # Each field is worth 60x the next: sec = (HH*60 + MM)*60 + SS.
        sec = 0.0
        for part in s.split(":"):
            sec = sec * 60 + float(part)
    else:
        sec = float(s)
    return days * 86400 + sec


def parse_stamp(s):
    # Snapshot timestamp -> datetime. The logger writes ISO 8601
    # (e.g. 2026-08-12 13:32:51); otherwise treat it as Unix epoch seconds.
    try:
        return dt.datetime.fromisoformat(s)
    except ValueError:
        return dt.datetime.fromtimestamp(float(s))


def node_name(args, comm):
    # Readable name for a process, from its command line:
    # 1) ROS2 installs executables as .../lib/<package>/<executable>.
    m = re.search(r"/lib/[^/\s]+/([^/\s]+)", args)
    if m:
        return m.group(1)
    # 2) Else the basename of the last path-like argument (e.g. a Python
    #    script). Tokens starting with '[' are kernel-thread names.
    paths = [tok for tok in args.split() if "/" in tok and not tok.startswith("[")]
    if paths:
        base = os.path.basename(paths[-1].rstrip("/"))
        if base:
            return base
    # 3) Last resort: ps's short command name.
    return comm or "unknown"


def is_ros(args, comm):
    # Default "is this ROS2?" rule: runs from the system ROS install (/opt/ros/),
    # a colcon workspace (install/, ros2_ws), or is the micro-ROS agent that
    # talks to the rover's controller board.
    return ("/opt/ros/" in args or "install/" in args or "ros2_ws" in args
            or comm.startswith("micro_ros"))


def read_rows(path):
    # One CSV -> list of dicts keyed by column name, every value stripped of
    # surrounding spaces. errors="replace" keeps odd bytes in command lines
    # from crashing the read.
    with open(path, newline="", encoding="utf-8", errors="replace") as f:
        reader = csv.DictReader(f)
        # Strip header names too, so " pid" still matches "pid".
        reader.fieldnames = [h.strip() for h in (reader.fieldnames or [])]
        missing = [c for c in REQUIRED if c not in reader.fieldnames]
        if missing:
            sys.exit(f"read_proc_csv: {os.path.basename(path)} is missing column(s): "
                     f"{', '.join(missing)}\n  found: {', '.join(reader.fieldnames)}")
        return [{k: v.strip() if isinstance(v, str) else v for k, v in row.items()}
                for row in reader]


def mem_partner(path):
    # proc_..._cpu_<stamp>.csv -> the matching proc_..._mem_<stamp>.csv in the
    # same folder (same snapshots, sorted by memory instead of CPU), or None.
    d, b = os.path.split(path)
    b2 = re.sub(r"_cpu_", "_mem_", b, count=1, flags=re.I)
    p = os.path.join(d, b2)
    return p if b2 != b and os.path.isfile(p) else None


def main():
    # ------------------------------------------------------ command line
    ap = argparse.ArgumentParser(description=__doc__.split("\n\n")[0])
    ap.add_argument("inputs", nargs="+", help="CSV file(s) and/or folder(s)")
    ap.add_argument("-o", "--output", help="output .mat (default Workspace\\<exp>.mat)")
    ap.add_argument("--merge-mem", action="store_true",
                    help="also add sightings from the matching proc_*_mem_* file")
    ap.add_argument("--all-procs", action="store_true",
                    help="keep every process (except the logger's own ps row)")
    ap.add_argument("--include", metavar="REGEX",
                    help="keep rows whose args or comm match REGEX (replaces the ROS2 rule)")
    ap.add_argument("--exclude", metavar="REGEX",
                    help="drop rows whose args or comm match REGEX")
    a = ap.parse_args()
    inc = re.compile(a.include) if a.include else None
    exc = re.compile(a.exclude) if a.exclude else None

    def keep(args, comm):
        # True = row goes into `data`, False = into `other`. --all-procs keeps
        # everything, else --include decides, else the ROS2 rule (is_ros);
        # --exclude is applied last and can veto any of them.
        hit = lambda rx: bool(rx.search(args) or rx.search(comm))
        ok = a.all_procs or (hit(inc) if inc else is_ros(args, comm))
        return ok and not (exc and hit(exc))

    # --------------------------------------------- read each CSV (= run)
    runs = []
    for path in expand_inputs(a.inputs):
        base = os.path.basename(path)
        device = "jetson" if "jetson" in base.lower() else "pi"
        rows = read_rows(path)
        n_mem = 0
        # --merge-mem: the CPU log only lists the top processes by CPU, so a
        # quiet node can be missing from some snapshots. The mem log (top by
        # memory) may list it there: add its rows for snapshots the CPU log
        # has (so collections stay the same) and PIDs it lacks (no duplicates).
        if a.merge_mem:
            mp = mem_partner(path)
            if mp is None:
                print(f"note: --merge-mem: no mem file next to {base}")
            else:
                stamps = {r["timestamp"] for r in rows}
                seen = {(r["timestamp"], r["pid"]) for r in rows}
                for r in read_rows(mp):
                    key = (r["timestamp"], r["pid"])
                    if key[0] in stamps and key not in seen:
                        rows.append(r)
                        seen.add(key)
                        n_mem += 1
        if not rows:
            print(f"skip {base}: no rows")
            continue

        # Collections = unique timestamps in time order, numbered 1, 2, 3, ...
        # (1-based so MATLAB can use them directly as indices).
        stamp_dt = {s: parse_stamp(s) for s in {r["timestamp"] for r in rows}}
        order = sorted(stamp_dt, key=lambda s: stamp_dt[s])
        dc_of = {s: i + 1 for i, s in enumerate(order)}
        # Seconds of day: the first snapshot's, plus time elapsed since it, so a
        # run that crosses midnight keeps counting past 86400 instead of wrapping.
        t0 = stamp_dt[order[0]]
        sod0 = t0.hour * 3600 + t0.minute * 60 + t0.second + t0.microsecond / 1e6
        tsec = [sod0 + (stamp_dt[s] - t0).total_seconds() for s in order]

        # Convert each row to numbers and sort it into ROS / other.
        ros, oth = [], []
        for r in rows:
            comm, args = r["comm"] or "", r["args"] or ""
            dc = dc_of[r["timestamp"]]                  # collection number
            pid = int(float(r["pid"]))                  # tolerate "1234.0"
            cpu = parse_time(r["time"])                 # cumulative CPU s
            pcpu = float(r["pcpu"])                     # lifetime %CPU
            rss = float(r["rss_kb"]) if r.get("rss_kb") else float("nan")  # optional
            if comm == "ps":
                continue                      # the logger's own snapshot command
            if keep(args, comm):
                # Node *name* for now; it becomes an index into the global node
                # list once every run has been read.
                ros.append((dc, cpu, pid, node_name(args, comm), pcpu, rss))
            else:
                oth.append((dc, cpu, pid, pcpu))
        if not ros:
            hint = "" if (a.include or a.all_procs) else \
                " (if ROS2 runs elsewhere on this device, use --include REGEX)"
            print(f"skip {base}: no ROS2 processes in {len(order)} collections{hint}")
            continue
        label = f"{device}_{stamp_of(path)}"          # e.g. pi_20260812_133251
        runs.append(dict(label=label, device=device, file=base, stamp=stamp_of(path),
                         t=tsec, ros=ros, oth=oth))
        extra = f", +{n_mem} rows from mem file" if a.merge_mem else ""
        print(f"run {len(runs)}: {label}  {len(order)} collections, "
              f"{len(ros)} ROS2 rows, {len(oth)} other rows{extra}")

    if not runs:
        sys.exit("read_proc_csv: no run had ROS2 processes - nothing saved.")

    # ------------------------------------------- build the MATLAB arrays
    # One node list shared by all runs, sorted case-insensitively (exact case
    # breaks ties), and a name -> 1-based index map for MATLAB.
    nodes = sorted({row[3] for r in runs for row in r["ros"]}, key=lambda s: (s.lower(), s))
    nidx = {n: i + 1 for i, n in enumerate(nodes)}
    # timedata is runs x (longest run); shorter runs are zero-padded on the
    # right (ncoll says how many entries are real).
    timedata = np.zeros((len(runs), max(len(r["t"]) for r in runs)))
    # dtype=object arrays are saved as MATLAB cell arrays, so data{r} and
    # other{r} can be a different-sized matrix per run.
    data = np.empty((len(runs), 1), dtype=object)
    other = np.empty((len(runs), 1), dtype=object)
    for i, r in enumerate(runs):
        timedata[i, :len(r["t"])] = r["t"]
        # ROS rows -> M x 6, node name swapped for its index; reshape keeps the
        # shape right even for an empty list. lexsort sorts by the LAST key
        # first: node index, then PID, then collection.
        D = np.array([(dc, cpu, pid, nidx[n], p, rss) for dc, cpu, pid, n, p, rss in r["ros"]],
                     dtype=float).reshape(-1, 6)
        data[i, 0] = D[np.lexsort((D[:, 0], D[:, 2], D[:, 3]))]
        # Non-ROS rows -> K x 4, ordered by PID then collection.
        O = np.array(r["oth"], dtype=float).reshape(-1, 4)
        other[i, 0] = O[np.lexsort((O[:, 0], O[:, 2]))] if len(O) else O

    def cell(strings):
        # list of str -> N x 1 object array = MATLAB N x 1 cell of char.
        return np.array(strings, dtype=object).reshape(-1, 1)

    # --------------------------------------------------------- save .mat
    # Default: Workspace\<stamp of first run>.mat next to this script. The
    # variable names are the ones plotRos2Procs.m reads (see docstring).
    out = a.output or os.path.join(HERE, "Workspace", runs[0]["stamp"] + ".mat")
    os.makedirs(os.path.dirname(os.path.abspath(out)), exist_ok=True)
    savemat(out, dict(labels=cell([r["label"] for r in runs]),
                      device=cell([r["device"] for r in runs]),
                      files=cell([r["file"] for r in runs]),
                      ncoll=np.array([[len(r["t"])] for r in runs], dtype=float),
                      timedata=timedata, nodes=cell(nodes), data=data, other=other),
            do_compression=True)

    # ------------------------------------------------- console summary
    # Per node: the PIDs it ran as, and in how many snapshots it appeared out
    # of the snapshots of the runs it appeared in (sightings x/y). A low ratio
    # means the node often fell out of the logger's top-N list.
    print(f"\n{len(nodes)} nodes (PIDs; sightings = collections listing the node):")
    w = max(len(n) for n in nodes)                     # column width for names
    for n in nodes:
        pids, sight, tot = set(), 0, 0
        for r in runs:
            rows = [row for row in r["ros"] if row[3] == n]
            pids |= {row[2] for row in rows}
            sight += len({row[0] for row in rows})     # distinct collections seen
            tot += len(r["t"]) if rows else 0          # collections in its runs
        print(f"  {n:<{w}}  PIDs {','.join(str(p) for p in sorted(pids)):<10}  "
              f"sightings {sight}/{tot}")
    print(f"\nsaved {out}")


if __name__ == "__main__":
    main()
