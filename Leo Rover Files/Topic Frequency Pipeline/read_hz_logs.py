#!/usr/bin/env python3
"""read_hz_logs.py - Leo Rover `ros2 topic hz` logs (hz_*.log) -> one .mat for plotRos2Hz.m

Usage
    python read_hz_logs.py <folder-or-log> [...] [-o Workspace\\<exp>.mat]
                           [--run-labels LABEL1,LABEL2,...]
                           [--source sim|pi|jetson|auto]
                           [--include REGEX] [--exclude REGEX]
                           [--drop-empty]

Inputs (a "run" = one capture session, one hz_*.log per topic):
    parent folder   each immediate subfolder holding hz_*.log files is one run
                    (sorted alphabetically, label = subfolder name)  [recommended]
    trial folder    a folder holding hz_*.log files directly is one run; if the
                    same topic appears more than once (Windows copies such as
                    hz__clock.log + hz__clock (11).log), it is split into runs
                    by copy slot: unsuffixed = run 1, lowest (N) = run 2, ...
    .log files      explicit files are one run (split the same way)

Saved to the .mat (nRuns runs x nTopics topics; read by plotRos2Hz.m):
    labels          {run x 1}      run label, e.g. 'sim_moving'
    source          {run x 1}      'sim', 'pi', 'jetson' or 'unknown'
    condition       {run x 1}      'stationary', 'moving' or 'unknown'
    folders         {run x 1}      folder the run's logs came from
    topics          {topic x 1}    canonical topic names, e.g. '/imu/data_raw'
                                   (sorted, case-insensitive)
    data            {run x topic}  M x 6 [reportIdx, avgRate_hz, min_s, max_s,
                                   std_s, window]; 0 x 6 if silent or absent
    present         [run x topic]  1 = a .log file existed for (run, topic)
    isSilent        [run x topic]  1 = file existed but had 0 rate reports
    hadWarning      [run x topic]  1 = "WARNING: topic [...] does not appear to
                                   be published yet" was printed
    hadShutdownErr  [run x topic]  1 = an rcl "failed to shutdown" / "failed to
                                   initialize wait set" line was printed
    saturated       [run x topic]  1 = window reached 10000 (or stopped growing)
    nReports        [run x topic]  number of parsed report pairs M
    logFiles        {run x topic}  source .log filename ('' if absent)

Terms
    report      one "average rate:" line + its "min/max/std dev/window" line,
                printed by ros2 topic hz about once per second
    window      number of message intervals currently in ros2 topic hz's ring
                buffer (default cap 10000). Until the cap is hit the buffer holds
                EVERY interval since the first message, so each report is a
                CUMULATIVE average from t = 0, not an independent 1 s sample
    saturated   window hit the cap: from then on each report is a rolling
                average over the last 10000 intervals only
    silent      the topic printed no reports (latched, idle or unpublished)
    safe name   the topic as written into the filename by the logger
                (hz_${topic//\\//_}.log: '/imu/data_raw' -> 'hz__imu_data_raw.log')

Needs: pip install numpy scipy   (parsing uses only the standard library)
"""
# ---------------------------------------------------------------- imports
# Standard library only for parsing; numpy/scipy are needed just to build
# the arrays and write the MATLAB .mat file at the end.
import argparse
import os
import re
import sys

# Fail early with a friendly message instead of a raw ImportError traceback.
try:
    import numpy as np
    from scipy.io import savemat
except ImportError:
    sys.exit("read_hz_logs: needs numpy and scipy. Run:  pip install numpy scipy")

# -------------------------------------------------------------- constants
# Folder this script lives in (Leo Rover Files\Topic Frequency Pipeline); the
# default output goes to HERE\Workspace whatever the terminal's current folder.
HERE = os.path.dirname(os.path.abspath(__file__))
# ros2 topic hz's default ring-buffer size (--window). Once `window` reaches
# it, the oldest interval is dropped for every new one.
WINDOW_CAP = 10000

# The two lines of one report, e.g.
#     average rate: 322.355
#     	min: 0.000s max: 0.296s std dev: 0.01377s window: 747
# [0-9.eE+-]+ also accepts a minus sign: in simulation, a /clock reset makes
# ros2 topic hz print negative intervals (min: -1.694s), which must still parse.
RATE_RE = re.compile(r"average rate:\s*([0-9.eE+-]+)")
STAT_RE = re.compile(r"min:\s*([0-9.eE+-]+)s\s+max:\s*([0-9.eE+-]+)s\s+"
                     r"std dev:\s*([0-9.eE+-]+)s\s+window:\s*(\d+)")
# Printed when the topic had no publisher (yet) when hz started; the exact
# topic name inside [...] is the best source for the canonical name.
WARN_RE = re.compile(r"WARNING:\s*topic\s*\[([^\]]+)\]")
# rcl teardown noise printed when `kill`/timeout stops ros2 topic hz.
SHUT_RE = re.compile(r"failed to (?:shutdown|initialize wait set)", re.I)
# Log filename: hz_<safe name>[ (N)].log. The optional " (N)" / "(N)" is the
# suffix Windows / browsers add to a duplicate download.
LOG_RE = re.compile(r"^hz_(.+?)\s*(?:\((\d+)\))?\.log$", re.I)

# Turning a safe name back into a topic path. The logger replaced every '/'
# with '_', so '/camera/camera_info' and '/camera_camera/info' both became
# '_camera_camera_info'; the true split is unknowable from the name alone.
# These known namespaces are restored first (longest first); everything else
# keeps its underscores ('/joint_states', '/cmd_vel', '/tf_static').
NAMESPACES = [
    ("mobile_base_sensors_", "/mobile_base/sensors/"),
    ("global_costmap_", "/global_costmap/"),
    ("local_costmap_", "/local_costmap/"),
    ("diagnostics_", "/diagnostics/"),
    ("camera_", "/camera/"),
    ("imu_", "/imu/"),
    ("leo_", "/leo/"),
]
# Known topic tails inside a namespace: Nav2 lifecycle nodes all publish
# <node>/transition_event, so 'amcl_transition_event' -> '/amcl/transition_event'.
SUFFIXES = [("_transition_event", "/transition_event")]

# Run-label keywords used to guess source / condition (see infer_meta).
SIM_WORDS = ("sim", "gazebo", "gz")
PI_WORDS = ("rover", "real", "phys")
STAT_WORDS = ("stat", "fixed", "idle", "non-mov", "non_mov", "nonmov", "not_mov", "not-mov")
MOVE_WORDS = ("mov", "drive", "vel")


# ------------------------------------------------------------ file parsing
def split_name(path):
    # hz__clock (11).log -> ('_clock', 11); hz__clock.log -> ('_clock', None).
    # Returns (None, None) for files that are not hz logs.
    m = LOG_RE.match(os.path.basename(path))
    if not m:
        return None, None
    return m.group(1), (int(m.group(2)) if m.group(2) else None)


def safe_to_topic(safe):
    # Fallback canonical name when no WARNING line names the topic:
    # strip the leading '_' left by the leading '/', restore known namespaces
    # and tails, and make sure the result starts with '/'.
    s = safe.lstrip("_")
    out = None
    for pre, rep in NAMESPACES:
        # Only a real prefix with something after it ('imu_data_raw' yes,
        # plain 'imu' no -> stays '/imu').
        if s.lower().startswith(pre) and len(s) > len(pre):
            rest = s[len(pre):]
            out = rep + rest
            break
    if out is None:
        out = "/" + s
    # Restore a known tail once (e.g. .../global_costmap_transition_event).
    for suf, rep in SUFFIXES:
        if out.endswith(suf) and len(out) > len(suf) + 1:
            out = out[: -len(suf)] + rep
            break
    return out if out.startswith("/") else "/" + out


def parse_log(path):
    """Parse one hz log into its report rows and flags.

    Lines are matched independently, so extra whitespace, CRLF endings and
    noise lines in between are harmless. A report is only kept once BOTH of
    its lines are seen; a trailing "average rate:" whose stats line was cut
    off by `kill` is dropped and counted in `truncated`.
    """
    rows, pending = [], None
    info = dict(warn_topic=None, had_warning=False, had_shutdown=False, truncated=0)
    # errors="replace": a half-written byte at the end of a killed log must
    # not crash the read.
    with open(path, encoding="utf-8", errors="replace") as f:
        text = f.read()
    for line in text.splitlines():                      # handles \n and \r\n
        m = WARN_RE.search(line)
        if m:
            info["had_warning"] = True
            info["warn_topic"] = info["warn_topic"] or m.group(1).strip()
            continue
        if SHUT_RE.search(line):
            info["had_shutdown"] = True
            continue
        m = RATE_RE.search(line)
        if m:
            # A second rate line with no stats in between means the first
            # report was truncated; keep only the newer one.
            if pending is not None:
                info["truncated"] += 1
            try:
                pending = float(m.group(1))
            except ValueError:
                pending = None                          # garbled number
            continue
        m = STAT_RE.search(line)
        if m and pending is not None:
            try:
                mn, mx, sd = (float(m.group(i)) for i in (1, 2, 3))
                win = int(m.group(4))
            except ValueError:
                pending = None
                continue
            # [reportIdx, avgRate_hz, min_s, max_s, std_s, window]; reportIdx
            # is 1-based so it can be used directly as a MATLAB index.
            rows.append([len(rows) + 1, pending, mn, mx, sd, win])
            pending = None
    if pending is not None:
        info["truncated"] += 1                          # rate line cut off at the end
    info["rows"] = rows
    # Saturated = the ring buffer filled (window at the cap) or the window
    # stopped growing between reports (hz only prints when new messages
    # arrived, so a non-growing window means intervals were being dropped).
    wins = [r[5] for r in rows]
    info["saturated"] = any(w >= WINDOW_CAP for w in wins) or \
        any(b <= a for a, b in zip(wins, wins[1:]))
    return info


# ------------------------------------------------------ input -> run groups
def logs_in(folder):
    # hz_*.log files directly inside folder (not recursive), sorted.
    return sorted(os.path.join(folder, f) for f in os.listdir(folder)
                  if os.path.isfile(os.path.join(folder, f)) and split_name(f)[0])


def split_by_slot(files, base_label):
    """Group one flat set of logs into runs.

    No topic appears twice -> one run. Otherwise each topic's copies are
    ordered unsuffixed first, then by ascending (N), and copy number j goes to
    run j ("slot" rule). Returns a list of (label, [files]) and a note string.
    """
    by_topic = {}
    for f in files:
        safe, n = split_name(f)
        by_topic.setdefault(safe.lower(), []).append((-1 if n is None else n, f))
    n_slots = max(len(v) for v in by_topic.values())
    if n_slots == 1:
        return [(base_label, files)], None
    slots = [[] for _ in range(n_slots)]
    for copies in by_topic.values():
        for j, (_, f) in enumerate(sorted(copies)):     # unsuffixed (-1) first
            slots[j].append(f)
    runs = [(f"{base_label}_run{j + 1}", sorted(s)) for j, s in enumerate(slots)]
    # Explain the grouping: which suffixes ended up in which run.
    parts = []
    for j, s in enumerate(slots):
        sfx = sorted({split_name(f)[1] for f in s}, key=lambda n: -1 if n is None else n)
        names = ", ".join("unsuffixed" if n is None else f"({n})" for n in sfx)
        parts.append(f"    run{j + 1}: {len(s)} logs [{names}]")
    note = (f"note: {base_label}: {len(files)} logs hold duplicate topics, so they were split "
            f"into {n_slots} runs by copy slot\n      (unsuffixed = run1, then ascending (N)):\n"
            + "\n".join(parts) +
            "\n      Name them with --run-labels; for 3+ trials or partial sets, one subfolder "
            "per trial is unambiguous.")
    return runs, note


def expand_inputs(items):
    """Turn the command-line inputs into a list of runs.

    Returns (runs, exp_name): runs = list of dicts with label / folder / files,
    exp_name = default experiment name (parent folder, else first label).
    """
    runs, exp_name, loose = [], None, []
    for item in items:
        item = os.path.normpath(item)                   # one slash style, no trailing \
        if os.path.isdir(item):
            subs = sorted((d for d in os.listdir(item)
                           if os.path.isdir(os.path.join(item, d))
                           and logs_in(os.path.join(item, d))), key=str.lower)
            direct = logs_in(item)
            if subs:
                # Parent experiment folder: one run per trial subfolder.
                if direct:
                    print(f"note: {item}: has trial subfolders, so its {len(direct)} loose "
                          f"hz_*.log file(s) are ignored")
                for d in subs:
                    p = os.path.join(item, d)
                    runs.append(dict(label=d, folder=p, files=logs_in(p)))
                exp_name = exp_name or os.path.basename(os.path.abspath(item))
            elif direct:
                # Trial folder (flat): one run, or several if topics repeat.
                groups, note = split_by_slot(direct, os.path.basename(os.path.abspath(item)))
                if note:
                    print(note)
                for lab, fs in groups:
                    runs.append(dict(label=lab, folder=item, files=fs))
            else:
                print(f"note: no hz_*.log files in {item} or its immediate subfolders")
        elif os.path.isfile(item):
            if not split_name(item)[0]:
                sys.exit(f"read_hz_logs: not an hz_*.log file: {item}")
            loose.append(os.path.abspath(item))
        else:
            sys.exit(f"read_hz_logs: not found: {item}")
    if loose:
        # Explicit files: grouped together, split by slot like a flat folder.
        base = os.path.basename(os.path.dirname(loose[0])) or "run"
        groups, note = split_by_slot(sorted(set(loose)), base)
        if note:
            print(note)
        for lab, fs in groups:
            runs.append(dict(label=lab, folder=os.path.dirname(loose[0]), files=fs))
    if not runs:
        sys.exit("read_hz_logs: no hz_*.log files found.")
    return runs, exp_name


# ------------------------------------------------------------- run metadata
def read_meta(folder):
    # Optional meta.txt in a trial folder: key=value lines (label=, source=,
    # condition=); blank lines and lines starting with # are ignored.
    p = os.path.join(folder, "meta.txt")
    meta = {}
    if os.path.isfile(p):
        with open(p, encoding="utf-8", errors="replace") as f:
            for line in f:
                line = line.strip()
                if line and not line.startswith("#") and "=" in line:
                    k, v = line.split("=", 1)
                    meta[k.strip().lower()] = v.strip()
    return meta


def infer_meta(label, active):
    # Guess where a run came from and what the rover was doing, from its label
    # and its active (non-silent) topics. `active` = set of canonical names.
    lab = label.lower()
    # 'pi' is matched as a whole word so that e.g. 'pipeline' or 'spin' do not
    # count; the other keywords are plain substrings.
    if any(w in lab for w in SIM_WORDS):
        source = "sim"
    elif "jetson" in lab:
        source = "jetson"
    elif re.search(r"(^|[^a-z])pi([^a-z]|$)", lab) or any(w in lab for w in PI_WORDS):
        source = "pi"
    elif "/clock" in active:
        source = "sim"          # only a simulator publishes /clock
    else:
        source = "unknown"
    # Stationary words are tested first so 'non-moving' is not read as moving.
    if any(w in lab for w in STAT_WORDS):
        condition = "stationary"
    elif any(w in lab for w in MOVE_WORDS):
        condition = "moving"
    elif "/cmd_vel" in active:
        condition = "moving"    # generic label, but velocity commands flowed
    else:
        condition = "unknown"
    return source, condition


def true_rate(rows):
    # Run-wide average rate, as in plotRos2Hz.m: the final cumulative average
    # if the window never saturated, else the mean of the saturated (rolling)
    # reports. 0 for a silent topic.
    if not rows:
        return 0.0
    wins = [r[5] for r in rows]
    sat, on = [], False
    for k, w in enumerate(wins):
        # Once saturated, every later report is a rolling average too.
        on = on or w >= WINDOW_CAP or (k > 0 and w <= wins[k - 1])
        sat.append(on)
    if not any(sat):
        return rows[-1][1]
    vals = [r[1] for r, s in zip(rows, sat) if s]
    return sum(vals) / len(vals)


def main():
    # ------------------------------------------------------ command line
    # The description is the first paragraph of the module docstring.
    ap = argparse.ArgumentParser(description=__doc__.split("\n\n")[0])
    ap.add_argument("inputs", nargs="+", help="experiment/trial folder(s) and/or hz_*.log file(s)")
    ap.add_argument("-o", "--output", help="output .mat (default Workspace\\<exp>.mat)")
    ap.add_argument("--run-labels", metavar="L1,L2,...",
                    help="comma-separated labels, one per run, in run order")
    ap.add_argument("--source", choices=["sim", "pi", "jetson", "auto"], default="auto",
                    help="force the source of every run (default: auto = infer)")
    ap.add_argument("--include", metavar="REGEX", help="keep only topics matching REGEX")
    ap.add_argument("--exclude", metavar="REGEX", help="drop topics matching REGEX")
    ap.add_argument("--drop-empty", action="store_true",
                    help="omit silent (0-report) logs instead of keeping them as silent")
    a = ap.parse_args()

    # Compile the optional include/exclude patterns once (None = not given).
    inc = re.compile(a.include, re.I) if a.include else None
    exc = re.compile(a.exclude, re.I) if a.exclude else None

    runs, exp_name = expand_inputs(a.inputs)
    if a.run_labels:
        labels = [s.strip() for s in a.run_labels.split(",")]
        if len(labels) != len(runs):
            sys.exit(f"read_hz_logs: --run-labels has {len(labels)} label(s) but "
                     f"{len(runs)} run(s) were found: {', '.join(r['label'] for r in runs)}")
        for r, lab in zip(runs, labels):
            r["label"] = lab

    # ------------------------------------------------- parse every log once
    # First pass: parse, and learn safe name -> exact topic from every WARNING
    # line seen in ANY run. A topic that only warned in one run (e.g.
    # /imu/data_raw while moving) then gets the same exact name in the runs
    # where it did not warn, so the runs line up on one topic list.
    learned = {}
    for r in runs:
        r["parsed"] = []
        for f in r["files"]:
            safe, _ = split_name(f)
            p = parse_log(f)
            p["safe"], p["file"] = safe, os.path.basename(f)
            if p["warn_topic"]:
                learned.setdefault(safe.lower(), p["warn_topic"])
            r["parsed"].append(p)

    # Second pass: canonical name per log, filters, metadata.
    for r in runs:
        logs = {}
        for p in r["parsed"]:
            # 1) its own WARNING line, 2) another run's WARNING for the same
            # safe name, 3) the namespace rules.
            t = p["warn_topic"] or learned.get(p["safe"].lower()) or safe_to_topic(p["safe"])
            t = t if t.startswith("/") else "/" + t
            if inc and not inc.search(t):
                continue
            if exc and exc.search(t):
                continue
            if a.drop_empty and not p["rows"]:
                continue
            if t in logs:
                # Same topic twice in one run would need the slot rule; keep
                # the one with more reports and say so.
                print(f"note: {r['label']}: two logs map to {t}; keeping the one with more reports")
                if len(p["rows"]) <= len(logs[t]["rows"]):
                    continue
            logs[t] = p
        r["logs"] = logs
        active = {t for t, p in logs.items() if p["rows"]}
        src, cond = infer_meta(r["label"], active)
        # Precedence: command line (--source, --run-labels) > meta.txt >
        # inference. The label is set before inference so that a meta.txt
        # label like 'pi_moving' also drives the source/condition guess.
        meta = read_meta(r["folder"])
        if not a.run_labels and "label" in meta:
            r["label"] = meta["label"]
            src, cond = infer_meta(r["label"], active)
        r["source"] = a.source if a.source != "auto" else meta.get("source", src).lower()
        r["condition"] = meta.get("condition", cond).lower()

    # ------------------------------------------- build the MATLAB arrays
    # One shared topic list across all runs, sorted case-insensitively (exact
    # case breaks ties), and a name -> column index map.
    topics = sorted({t for r in runs for t in r["logs"]}, key=lambda s: (s.lower(), s))
    if not topics:
        sys.exit("read_hz_logs: no topics left after --include/--exclude/--drop-empty.")
    col = {t: j for j, t in enumerate(topics)}
    nR, nT = len(runs), len(topics)
    # dtype=object arrays are saved by savemat as MATLAB cell arrays, so each
    # (run, topic) cell can hold a different-sized M x 6 matrix.
    data = np.empty((nR, nT), dtype=object)
    files = np.empty((nR, nT), dtype=object)
    flags = {k: np.zeros((nR, nT)) for k in
             ("present", "isSilent", "hadWarning", "hadShutdownErr", "saturated", "nReports")}
    for i, r in enumerate(runs):
        for j in range(nT):
            data[i, j] = np.zeros((0, 6))               # absent / silent default
            files[i, j] = ""
        for t, p in r["logs"].items():
            j = col[t]
            data[i, j] = np.array(p["rows"], dtype=float).reshape(-1, 6)
            files[i, j] = p["file"]
            flags["present"][i, j] = 1
            flags["isSilent"][i, j] = float(not p["rows"])
            flags["hadWarning"][i, j] = float(p["had_warning"])
            flags["hadShutdownErr"][i, j] = float(p["had_shutdown"])
            flags["saturated"][i, j] = float(p["saturated"])
            flags["nReports"][i, j] = len(p["rows"])

    def cell(strings):
        # Python list of str -> N x 1 object array = MATLAB N x 1 cell of char.
        c = np.empty((len(strings), 1), dtype=object)
        for i, s in enumerate(strings):
            c[i, 0] = s
        return c

    # --------------------------------------------------------- save .mat
    # Default output: Workspace\<experiment>.mat next to this script, where
    # <experiment> is the parent folder name, else the first run label.
    name = re.sub(r"[^\w\-.]", "_", exp_name or runs[0]["label"])
    out = a.output or os.path.join(HERE, "Workspace", name + ".mat")
    os.makedirs(os.path.dirname(os.path.abspath(out)), exist_ok=True)
    # Variable names here are the ones plotRos2Hz.m reads (see docstring).
    savemat(out, dict(labels=cell([r["label"] for r in runs]),
                      source=cell([r["source"] for r in runs]),
                      condition=cell([r["condition"] for r in runs]),
                      folders=cell([os.path.abspath(r["folder"]) for r in runs]),
                      topics=cell(topics), data=data, logFiles=files, **flags),
            do_compression=True)

    # ------------------------------------------------- console summary
    # Per run: metadata, then one line per topic. "true Hz" is the run-wide
    # average (see true_rate); notes flag saturation, warnings and silence.
    w = max(len(t) for t in topics)                     # column width for names
    for i, r in enumerate(runs):
        n_act = sum(1 for p in r["logs"].values() if p["rows"])
        n_sil = len(r["logs"]) - n_act
        print(f"\nrun {i + 1}: {r['label']}  source={r['source']}  condition={r['condition']}  "
              f"{n_act} active, {n_sil} silent topics  ({r['folder']})")
        print(f"  {'topic':<{w}}  {'reports':>7}  {'window':>6}  {'true Hz':>9}  notes")
        for t in sorted(r["logs"], key=lambda s: (s.lower(), s)):
            p = r["logs"][t]
            rows = p["rows"]
            notes = []
            if not rows:
                notes.append("silent")
            if p["saturated"]:
                notes.append(f"SATURATED (window {WINDOW_CAP})")
            if p["had_warning"]:
                notes.append("warning: not published yet at start")
            if p["had_shutdown"]:
                notes.append("rcl shutdown error")
            if p["truncated"]:
                notes.append(f"{p['truncated']} truncated report(s) dropped")
            last_w = f"{rows[-1][5]:d}" if rows else "-"
            print(f"  {t:<{w}}  {len(rows):>7}  {last_w:>6}  {true_rate(rows):>9.2f}  "
                  f"{'; '.join(notes)}")
    print(f"\n{nR} run(s), {nT} topics")
    print(f"saved {out}")


if __name__ == "__main__":
    main()
