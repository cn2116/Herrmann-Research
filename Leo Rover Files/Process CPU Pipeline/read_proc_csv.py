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
# ---------------------------------------------------------------- imports
# Standard library only for parsing; numpy/scipy are needed just to build
# the arrays and write the MATLAB .mat file at the end.
import argparse
import csv
import datetime as dt
import os
import re
import sys

# Fail early with a friendly message instead of a raw ImportError traceback.
try:
    import numpy as np
    from scipy.io import savemat
except ImportError:
    sys.exit("read_proc_csv: needs numpy and scipy. Run:  pip install numpy scipy")

# -------------------------------------------------------------- constants
# Folder this script lives in (Leo Rover Files\Process CPU Pipeline); the
# default output goes to HERE\Workspace whatever the terminal's current folder.
HERE = os.path.dirname(os.path.abspath(__file__))
# Columns every input CSV must have (the logger writes these from `ps`):
#   timestamp = when the snapshot was taken, pid = process id,
#   pcpu = ps %CPU (lifetime average), time = ps TIME (cumulative CPU),
#   comm = short command name, args = full command line.
REQUIRED = ["timestamp", "pid", "pcpu", "time", "comm", "args"]
# The YYYYMMDD_HHMMSS stamp embedded in log filenames, e.g. 20260812_133251.
STAMP = re.compile(r"(\d{8}_\d{6})")
# Filename patterns picked up when a *folder* is given on the command line:
# the CPU-sorted logs from the Pi (proc_by_cpu_*) and the Jetson
# (proc_jetson_cpu_*). The memory-sorted logs are only used via --merge-mem.
CPU_GLOBS = (re.compile(r"^proc_by_cpu_.*\.csv$", re.I),
             re.compile(r"^proc_jetson_cpu_.*\.csv$", re.I))


def stamp_of(path):
    # Return the YYYYMMDD_HHMMSS stamp from a filename; if the name has no
    # stamp, fall back to the filename without its extension.
    m = STAMP.search(os.path.basename(path))
    return m.group(1) if m else os.path.splitext(os.path.basename(path))[0]


def expand_inputs(items):
    # Turn the command-line inputs (files and/or folders) into a sorted,
    # de-duplicated list of CSV paths.
    files = []
    for item in items:
        if os.path.isdir(item):
            # Folder: take every file whose name matches one of CPU_GLOBS.
            found = [os.path.join(item, f) for f in os.listdir(item)
                     if any(g.match(f) for g in CPU_GLOBS)]
            if not found:
                print(f"note: no proc_by_cpu_*.csv / proc_jetson_cpu_*.csv in {item}")
            files.extend(found)
        elif os.path.isfile(item):
            # Explicit file: use it as-is, whatever its name.
            files.append(item)
        else:
            sys.exit(f"read_proc_csv: not found: {item}")
    # set() drops duplicates (same file given twice, or via file + folder);
    # sorting by stamp puts runs in chronological order, filename breaks ties
    # (e.g. a Pi and a Jetson log with the same stamp).
    files = sorted(set(os.path.abspath(f) for f in files),
                   key=lambda f: (stamp_of(f), os.path.basename(f)))
    if not files:
        sys.exit("read_proc_csv: no input CSV files.")
    return files


def parse_time(s):
    """ps TIME: integer seconds, or [DD-]HH:MM:SS (MM:SS also accepted)."""
    s = s.strip()
    days = 0
    # Optional "DD-" day prefix (ps uses it once a process passes 24 h CPU).
    if "-" in s:
        d, s = s.split("-", 1)
        days = int(d)
    if ":" in s:
        # HH:MM:SS or MM:SS: each field is worth 60x the next one, so
        # fold left-to-right: sec = (HH*60 + MM)*60 + SS.
        sec = 0.0
        for part in s.split(":"):
            sec = sec * 60 + float(part)
    else:
        # Already plain seconds.
        sec = float(s)
    return days * 86400 + sec


def parse_stamp(s):
    # Snapshot timestamp -> datetime. The logger normally writes ISO 8601
    # (e.g. 2026-08-12T13:32:51); if that fails, treat it as Unix epoch seconds.
    s = s.strip()
    try:
        return dt.datetime.fromisoformat(s)
    except ValueError:
        return dt.datetime.fromtimestamp(float(s))   # epoch seconds fallback


def node_name(args, comm):
    # Pick a readable name for a process from its command line.
    # 1) ROS2 installs executables as .../lib/<package>/<executable>, so the
    #    path component after lib/<package>/ is the node's executable name.
    m = re.search(r"/lib/[^/\s]+/([^/\s]+)", args)
    if m:
        return m.group(1)
    # 2) Otherwise use the basename of the last path-like argument (e.g. a
    #    Python script). Tokens starting with '[' are kernel-thread names.
    paths = [tok for tok in args.split() if "/" in tok and not tok.startswith("[")]
    if paths:
        base = os.path.basename(paths[-1].rstrip("/"))
        if base:
            return base
    # 3) Last resort: ps's short command name.
    return comm.strip() or "unknown"


def is_ros(args, comm):
    # Default rule for "is this a ROS2 process?": it runs from the system ROS
    # install (/opt/ros/), from a colcon workspace (install/, ros2_ws), or it
    # is the micro-ROS agent that talks to the rover's controller board.
    return ("/opt/ros/" in args or "install/" in args or "ros2_ws" in args
            or comm.startswith("micro_ros"))


def read_rows(path):
    # Read one CSV into a list of dicts (one per row, keyed by column name).
    # errors="replace" keeps odd bytes in command lines from crashing the read.
    with open(path, newline="", encoding="utf-8", errors="replace") as f:
        reader = csv.DictReader(f)
        # Strip stray spaces from header names so " pid" still matches "pid".
        header = [h.strip() for h in (reader.fieldnames or [])]
        # Stop with a clear message if a required column is missing.
        missing = [c for c in REQUIRED if c not in header]
        if missing:
            sys.exit(f"read_proc_csv: {os.path.basename(path)} is missing column(s): "
                     f"{', '.join(missing)}\n  found: {', '.join(header)}")
        # Use the cleaned names as the dict keys for every row.
        reader.fieldnames = header
        return list(reader)


def mem_partner(path):
    # For proc_..._cpu_<stamp>.csv, return the matching proc_..._mem_<stamp>.csv
    # in the same folder (same snapshots, sorted by memory instead of CPU),
    # or None if there is no such file.
    d, b = os.path.split(path)
    b2 = re.sub(r"_cpu_", "_mem_", b, count=1, flags=re.I)
    p = os.path.join(d, b2)
    return p if b2 != b and os.path.isfile(p) else None


def main():
    # ------------------------------------------------------ command line
    # The description is the first paragraph of the module docstring.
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

    # Compile the optional include/exclude patterns once (None = not given).
    inc = re.compile(a.include) if a.include else None
    exc = re.compile(a.exclude) if a.exclude else None

    def keep(args, comm):
        # Decide whether a row goes into `data` (kept) or `other` (not kept).
        # Priority: --all-procs keeps everything; else --include decides;
        # else the built-in ROS2 rule (is_ros) decides.
        if a.all_procs:
            ok = True
        elif inc:
            ok = bool(inc.search(args) or inc.search(comm))
        else:
            ok = is_ros(args, comm)
        # --exclude is applied last and can veto any of the above.
        if ok and exc and (exc.search(args) or exc.search(comm)):
            ok = False
        return ok

    # --------------------------------------------- read each CSV (= run)
    runs = []
    for path in expand_inputs(a.inputs):
        base = os.path.basename(path)
        # Device comes from the filename: proc_jetson_* = Jetson, else Pi.
        device = "jetson" if "jetson" in base.lower() else "pi"
        rows = read_rows(path)
        n_mem = 0
        # Optional --merge-mem: the CPU log only lists the top processes by
        # CPU, so a quiet node can be missing from some snapshots. The mem log
        # (top by memory) may list it there; add those rows to fill gaps.
        if a.merge_mem:
            mp = mem_partner(path)
            if mp is None:
                print(f"note: --merge-mem: no mem file next to {base}")
            else:
                # Snapshot times present in the CPU log...
                stamps = {r["timestamp"].strip() for r in rows}
                # ...and (snapshot, PID) pairs it already has.
                seen = {(r["timestamp"].strip(), r["pid"].strip()) for r in rows}
                for r in read_rows(mp):
                    key = (r["timestamp"].strip(), r["pid"].strip())
                    # Only add a mem row if its snapshot exists in the CPU log
                    # (so collections stay the same) and the PID isn't already
                    # listed in that snapshot (no duplicates).
                    if key[0] in stamps and key not in seen:
                        rows.append(r)
                        seen.add(key)
                        n_mem += 1
        if not rows:
            print(f"skip {base}: no rows")
            continue

        # collections = unique timestamps in time order
        # Parse each distinct timestamp string once.
        stamp_dt = {}
        for r in rows:
            s = r["timestamp"].strip()
            if s not in stamp_dt:
                stamp_dt[s] = parse_stamp(s)
        # Sort the snapshot times chronologically and number them 1, 2, 3, ...
        # (1-based so they can be used directly as MATLAB indices).
        order = sorted(stamp_dt, key=lambda s: stamp_dt[s])
        dc_of = {s: i + 1 for i, s in enumerate(order)}
        # Seconds-of-day of the first snapshot.
        t0 = stamp_dt[order[0]]
        sod0 = t0.hour * 3600 + t0.minute * 60 + t0.second + t0.microsecond / 1e6
        # seconds of day, kept monotonic across midnight
        # (first snapshot's seconds-of-day + time elapsed since it, so a run
        # that crosses midnight keeps counting up past 86400 instead of wrapping).
        tsec = [sod0 + (stamp_dt[s] - t0).total_seconds() for s in order]

        # Convert each CSV row to numbers and sort it into ROS / other.
        ros, oth = [], []
        for r in rows:
            comm, args = (r["comm"] or "").strip(), (r["args"] or "").strip()
            dc = dc_of[r["timestamp"].strip()]          # collection number
            pid = int(float(r["pid"]))                  # tolerate "1234.0"
            cpu = parse_time(r["time"])                 # cumulative CPU s
            pcpu = float(r["pcpu"])                     # lifetime %CPU
            # rss_kb (resident memory) is optional; NaN when absent/empty.
            rss = float(r["rss_kb"]) if r.get("rss_kb", "").strip() else float("nan")
            if comm == "ps":
                continue                      # the logger's own snapshot command
            if keep(args, comm):
                # ROS row keeps the node *name* for now; it becomes an index
                # into the global node list once every run has been read.
                ros.append((dc, cpu, pid, node_name(args, comm), pcpu, rss))
            else:
                oth.append((dc, cpu, pid, pcpu))
        # A run with no ROS rows is useless for the plots: skip it, with a hint.
        if not ros:
            hint = "" if (a.include or a.all_procs) else \
                " (if ROS2 runs elsewhere on this device, use --include REGEX)"
            print(f"skip {base}: no ROS2 processes in {len(order)} collections{hint}")
            continue
        # Store everything about this run; label is e.g. pi_20260812_133251.
        label = f"{device}_{stamp_of(path)}"
        runs.append(dict(label=label, device=device, file=base, stamp=stamp_of(path),
                         t=tsec, ros=ros, oth=oth, n_mem=n_mem))
        extra = f", +{n_mem} rows from mem file" if a.merge_mem else ""
        print(f"run {len(runs)}: {label}  {len(order)} collections, "
              f"{len(ros)} ROS2 rows, {len(oth)} other rows{extra}")

    if not runs:
        sys.exit("read_proc_csv: no run had ROS2 processes - nothing saved.")

    # ------------------------------------------- build the MATLAB arrays
    # One shared node list across all runs, sorted case-insensitively (exact
    # case breaks ties), and a name -> 1-based index map for MATLAB.
    nodes = sorted({row[3] for r in runs for row in r["ros"]}, key=lambda s: (s.lower(), s))
    nidx = {n: i + 1 for i, n in enumerate(nodes)}
    # timedata is a rectangular runs x (longest run) matrix; shorter runs are
    # zero-padded on the right (ncoll says how many entries are real).
    nmax = max(len(r["t"]) for r in runs)
    timedata = np.zeros((len(runs), nmax))
    # dtype=object column arrays are saved by savemat as MATLAB cell arrays,
    # so data{r} / other{r} can be a different-sized matrix per run.
    data = np.empty((len(runs), 1), dtype=object)
    other = np.empty((len(runs), 1), dtype=object)
    for i, r in enumerate(runs):
        timedata[i, :len(r["t"])] = r["t"]
        # ROS rows -> M x 6 float matrix, swapping the node name for its index.
        # reshape(-1, 6) keeps the shape right even if the list were empty.
        D = np.array([(dc, cpu, pid, nidx[n], p, rss) for dc, cpu, pid, n, p, rss in r["ros"]],
                     dtype=float).reshape(-1, 6)
        # np.lexsort sorts by the LAST key first, so this orders rows by
        # node index, then PID, then collection.
        D = D[np.lexsort((D[:, 0], D[:, 2], D[:, 3]))]        # node, pid, dc
        # Non-ROS rows -> K x 4 matrix, ordered by PID then collection.
        O = np.array(r["oth"], dtype=float).reshape(-1, 4)
        if len(O):
            O = O[np.lexsort((O[:, 0], O[:, 2]))]              # pid, dc
        data[i, 0], other[i, 0] = D, O

    def cell(strings):
        # Python list of str -> N x 1 object array = MATLAB N x 1 cell of char.
        c = np.empty((len(strings), 1), dtype=object)
        for i, s in enumerate(strings):
            c[i, 0] = s
        return c

    # --------------------------------------------------------- save .mat
    # Default output: Workspace\<stamp of first run>.mat next to this script.
    out = a.output or os.path.join(HERE, "Workspace", runs[0]["stamp"] + ".mat")
    os.makedirs(os.path.dirname(os.path.abspath(out)), exist_ok=True)
    # Variable names here are the ones plotRos2Procs.m reads (see docstring).
    savemat(out, dict(labels=cell([r["label"] for r in runs]),
                      device=cell([r["device"] for r in runs]),
                      files=cell([r["file"] for r in runs]),
                      ncoll=np.array([[len(r["t"])] for r in runs], dtype=float),
                      timedata=timedata, nodes=cell(nodes), data=data, other=other),
            do_compression=True)

    # ------------------------------------------------- console summary
    # For each node: which PIDs it had, and in how many snapshots it appeared
    # out of the snapshots of the runs it appeared in (sightings x/y). A low
    # ratio means the node often fell out of the logger's top-N list.
    print(f"\n{len(nodes)} nodes (PIDs; sightings = collections listing the node):")
    w = max(len(n) for n in nodes)                     # column width for names
    for n in nodes:
        pids, sight, tot = set(), 0, 0
        for r in runs:
            rows = [row for row in r["ros"] if row[3] == n]
            pids |= {row[2] for row in rows}           # every PID it ran as
            sight += len({row[0] for row in rows})     # distinct collections seen
            tot += len(r["t"]) if rows else 0          # collections in its runs
        print(f"  {n:<{w}}  PIDs {','.join(str(p) for p in sorted(pids)):<10}  "
              f"sightings {sight}/{tot}")
    print(f"\nsaved {out}")


if __name__ == "__main__":
    main()
