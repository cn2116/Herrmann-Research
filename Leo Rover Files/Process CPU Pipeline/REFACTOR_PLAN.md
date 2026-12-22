# Refactor plan: simplify plotRos2Procs.m

This file is a prompt for an agent. Part 1 is the refactor to carry out now.
Part 2 is a catalog of features that the refactor removes and that the user
may ask to have added back, one at a time, later.

Work in this folder (`Leo Rover Files/Process CPU Pipeline/`). Files involved:

| File | Role | Change |
|---|---|---|
| `plotRos2Procs.m` | MATLAB plotting script, 763 lines | Rewrite (target: 250-300 lines) |
| `README.txt` | User instructions | Update sections 4, 5 and 6 to match |
| `read_proc_csv.py` | Turns the `proc_*.csv` logs into `Workspace/<exp>.mat` | Do not change |
| `Workspace/20260812_133251.mat` | Test input | Do not change |

The pre-refactor script is in git at commit `3096d97`. Read it before
starting, and use it as the source for anything in Part 2:

    git show 3096d97:"Leo Rover Files/Process CPU Pipeline/plotRos2Procs.m"

Do not commit unless the user asks.

### Order of work

1. Run the old script once and save its console output and PNG list (see
   "Verification").
2. Rewrite `plotRos2Procs.m` as described in Part 1.
3. **Edit `README.txt`** so it matches the new script (see "Edit README.txt").
   This step is required: the refactor is not finished while the README still
   describes the old settings and plots.
4. Run the verification checklist and report.


## Part 1: the refactor

### Goal

The current script estimates sub-second CPU times by inferring each process's
age from the ps `%CPU` column (`refineCpu`, `refinedRates`), and layers the
result onto every rate-based plot with error bands, fallbacks and diagnostics.
That is about 200 lines of maths and most of the script's difficulty.

Replace it with one idea: **every plot is drawn from a node's cumulative CPU
time (ps TIME) at each snapshot.**

- Stair plots draw the cumulative curve.
- Rate plots draw its slope over a moving window.
- The capacity plot draws that slope divided by the number of cores.

The user has accepted these costs:

- Rates resolve in steps of 1/`rateWin_s` of a core per PID (about 3% of a
  core at 30 s), because TIME is in whole seconds. Light nodes look stepped.
- A node missing from a snapshot is drawn as flat (zero rate), not as
  "unobserved". The log only holds the top 40 processes by CPU, so a missing
  node was using very little.
- There are no error bands.

### Input data (unchanged)

The `.mat` holds, for `nRuns` runs (one run = one CSV log):

| Variable | Contents |
|---|---|
| `labels`, `device` | Per run: label (used in filenames) and `'pi'` or `'jetson'` |
| `nodes` | Names of the ROS2 nodes; rows of `data` refer to them by index |
| `timedata` | `nRuns` x max collections, snapshot times in seconds, zero-padded |
| `ncoll` | Per run: number of real collections (snapshots) |
| `data{r}` | ROS2 rows: `[dc, cpu_s, pid, nodeIdx, pcpu, rss_kb]` |
| `other{r}` | Non-ROS rows: `[dc, cpu_s, pid, pcpu]`, may be empty |

`dc` is the collection index (1, 2, ...), `cpu_s` is ps TIME in whole seconds.
Snapshots are about 3 s apart. A node can have several PIDs in one run. The
`pcpu` and `rss_kb` columns are no longer used by the plotting script.

Keep the `ncoll` variable required; drop the fallback for older `.mat` files
that lack it.

### Settings block

Keep the settings at the top of the file as the only part the user edits:

    want.nodeStair    = true;   % <node>_stair.png
    want.nodeRate     = true;   % <node>_rate.png
    want.sessionStair = true;   % session_<label>_stair.png
    want.sessionRate  = true;   % session_<label>_rate.png
    want.capacity     = true;   % session_<label>_capacity.png

    matFile     = fullfile('Workspace', '20260812_133251.mat');
    plotsDir    = ...           % keep the current value (Leo Rover Plots\CPU Process Plots)
    outDir      = '';           % '' = <plotsDir>\<matFile name>
    saveFigures = true;
    nCores      = struct('pi', 4, 'jetson', 6);
    rateWin_s   = 30;           % window for the CPU rate (s)
    nodeFilter  = {};           % {} = all nodes; case-insensitive substrings

Remove `plotsToMake` and its validation, `smoothWin_s`, `pcpuQuant`,
`stampRes_s` and the `qz` struct. Keep the comment on `nCores` about checking
the Jetson model.

### Computation

Two local functions replace `pidList`, `nodeSeries`, `refineCpu` and
`refinedRates`.

**`[cum, nP] = cumCpu(dc, cpu, pid, n)`** returns the cumulative CPU of a set
of PIDs on all `n` collections of the run, as an `n` x 1 vector:

- For each PID: TIME minus that PID's first TIME, at its sightings.
- Hold the value flat between sightings and after the last one; use 0 before
  the first sighting.
- Sum over the PIDs. `nP` is the number of PIDs.
- If a PID has two rows for the same collection, keep the first (the old
  `pidList` did this with `unique`).

**`rate = windowRate(e, cum, W)`** returns the slope of `cum` over a window of
`W` seconds centred on each collection. `e` is the elapsed time of each
collection; `cum` may be a matrix with one column per node:

    t0 = max(e - W/2, e(1));   t1 = min(e + W/2, e(end));
    rate = (interp1(e, cum, t1) - interp1(e, cum, t0)) ./ (t1 - t0);

The window shrinks at both ends of the run. `interp1` needs `e` to be strictly
increasing, so assert that after computing it and give an error that names the
run if it is not.

Per run `r`, compute once for **all** nodes (the filter applies only when
plotting):

| Name | Size | Meaning |
|---|---|---|
| `E{r}` | n x 1 | Elapsed time of each collection, first = 0 |
| `CUM{r}` | n x nNodes | `cumCpu` per node; zero column if the node is not in the run |
| `SEEN{r}` | n x nNodes logical | True where any PID of the node was sighted |
| `RATE{r}` | n x nNodes | `windowRate(E{r}, CUM{r}, rateWin_s)`, in cores |
| `OTHER{r}` | n x 1 | `windowRate` of `cumCpu` over all of `other{r}`'s PIDs |
| `NPID(r,:)` | 1 x nNodes | Number of PIDs per node |

A node's total CPU for the run is `CUM{r}(end, idx)`. A node is in the run if
`NPID(r, idx) > 0`.

Keep the console summary table per run (node, PIDs, TIME in s, % of rover =
total / session length / cores x 100). **Its numbers must be identical to the
old script's**, because that maths is unchanged; use this as the regression
check. Remove every `refine ...` diagnostic line.

### Plots

Five plot types. Output folders and filenames stay as they are now:
`<plotsDir>/<exp>/<node>/<node>_stair.png`, `<plotsDir>/<exp>/session_<label>/session_<label>_rate.png`,
and so on.

1. **`nodeStair`**: one figure per selected node, one line per run.
   `stairs` of the cumulative CPU at the node's sightings
   (`E{r}(SEEN)` against `CUM{r}(SEEN)`), with dot markers. Keep the existing
   `stairFigure` builder, title, axis labels and the subtitle note about the
   number of PIDs.
2. **`sessionStair`**: the same builder with every selected node of one run on
   one axes, legend outside, nodes ordered by total CPU, largest first.
3. **`nodeRate`**: one figure per selected node, one tile per run, up to 4
   tiles per row. Each tile is a single line: `RATE` against `E`. All tiles of
   a figure share one y limit: the largest value rounded up to the next 0.1,
   at least 0.5. Y label: "CPU s per elapsed s". Subtitle: the window length
   and the resolution, for example "30 s moving window; TIME is whole seconds,
   so steps of 1/30 core per PID".
4. **`sessionRate`**: the same builder with one tile per selected node of one
   run, ordered by total CPU, tile title = node name and total TIME in s.
5. **`capacity`**: one figure per run, a single axes. Stacked `area` of
   `RATE{r} * 100 / nCores` for every node in the run, largest total at the
   bottom, then `OTHER{r}` on top in light gray named
   "other, visible (top-40)". Y limit: at least 25%, rounded up to the next
   5%; draw a dashed line at 100% if reached. Legend above the plot in
   columns. This plot ignores `nodeFilter`: it describes the whole rover.

Remove the ratio heatmap, the bar panel of the capacity plot, and the
functions `drawRateTile`, `drawBars`, `drawBand` and `rateAxisMax` (the y limit
becomes two lines inside the rate figure builder).

### Style and plumbing

- Use one fixed colour list that reads on light and dark backgrounds: the
  current 12 colours with Tomato in place of White and Olive in place of
  Yellow. Extend with `lines()` if there are more runs or nodes than colours.
  Remove the hidden-figure theme probe and the `sty` struct.
- Keep: paths resolved against the script's own folder, the `nodeFilter` error
  that lists the available nodes, the filename suffix for filtered session
  figures (`_<node>` or `_selected`), `safeName`, `savePng` at 200 dpi, the
  final "Wrote N PNGs" line, and `close all force` under
  `batchStartupOptionUsed`.
- Keep the header comment, rewritten to describe the new layout, and the
  "Terms used below" list without the `%CPU` entry.
- Comment at the level of the current file: one line of intent per step, no
  line-by-line narration.

### Add-back catalog inside the script

End the script with a comment block titled `OPTIONAL ADD-BACKS`, placed after
the last local function. For each entry of Part 2 give three lines: its name,
what it shows, and where its code lives in commit `3096d97` (function names or
section headings). Add a first line that points to this file for the details.
The block is the guide for a later agent or reader who opens only the `.m`
file, so keep it under 40 lines.

### Edit README.txt

Read `README.txt` in full first, then edit it in place. Keep its plain-text
format, heading style and Windows-style paths.

- Section 4 (plot step): replace the `plotsToMake` instructions with the
  `want.*` flags; remove the removed settings; add `rateWin_s`.
- Section 5 (reading the plots): rewrite the rate and capacity descriptions;
  delete the ratio plot and every mention of refinement, bands, lifetime
  average and unobserved intervals; state the rate resolution limit.
- Section 6 (troubleshooting): delete entries about refinement or removed
  settings.
- Leave sections 1-3 and 7 alone, except that section 7 (logger tips) may gain
  one line: recording CPU ticks from `/proc/<pid>/stat` would give 10 ms
  resolution if finer rates are ever needed.

### Verification

MATLAB is on the PATH. From this folder run:

    matlab -batch "plotRos2Procs"

Before rewriting, run the old script once the same way and save its console
output and the list of PNGs it writes (set `outDir` to a scratch folder for
that run so the existing plots in `plotsDir` are not overwritten, then restore it).

The refactor is done when:

1. The new script runs without errors or warnings on
   `Workspace/20260812_133251.mat`.
2. The per-run summary table matches the old output number for number.
3. It writes the same PNGs as before, minus the `*_ratio.png` files.
4. For one node, the last value of its stair line equals its TIME total in
   the summary table, and the mean of its rate line times the session length
   is close to that total.
5. Setting `nodeFilter = {'micro_ros_agent'}` produces only that node's
   figures plus suffixed session figures, and a filter that matches nothing
   stops with the list of nodes.
6. Look at one PNG of each of the five types and confirm that titles, legends
   and axis labels are readable and nothing overlaps.
7. `README.txt` mentions no setting or plot that no longer exists.

Report the old and new line counts, and anything in the list above that could
not be checked.


## Part 2: optional add-backs

Each entry can be added on its own unless it names a prerequisite. When the
user asks for one, port the code from commit `3096d97`, adapt it to the new
data layout (`E`, `CUM`, `SEEN`, `RATE`, `OTHER`, `NPID`), give it its own
`want.*` flag or setting, update the `OPTIONAL ADD-BACKS` block in the script
(move the entry out of it), and update `README.txt`.

Rough costs are lines added to the script.

### A. %CPU refinement (about 150 lines)

Sub-second CPU estimates. ps `%CPU` is 100 x CPU / age, cut to 0.1; with TIME
it bounds the process's age, and at that age each sighting bounds the CPU to
better than a second. Worth it only for processes younger than about 1000 s at
the time of the log; older ones fall back to TIME.

- Source: `refineCpu`, `refinedRates`, `pidList`; settings `smoothWin_s`,
  `pcpuQuant`, `stampRes_s`.
- Port: keep `refineCpu` as it is. Have it feed a refined cumulative curve per
  node, so `windowRate` still produces the rate and nothing else changes.
- Prerequisite for B, C and the refined parts of D and F.

### B. Error band on the rate line (about 20 lines, needs A)

Shaded band of plus or minus the refinement error around the rate line.

- Source: `smErr` in `refinedRates`, `drawBand`, and its call in
  `drawRateTile`.

### C. Refinement diagnostics (about 15 lines, needs A)

One console line per PID: estimated age, how many sightings were tightened,
and why a PID fell back to TIME.

- Source: the `info` struct in `refinedRates` and the `fprintf` loop in the
  compute section.

### D. TIME bars under the rate line (about 25 lines)

Bars of the raw rate between consecutive snapshots (TIME increase / gap), so
the area of each bar is recorded CPU. Shows the 1 s quantisation directly.

- Source: `rate` in `nodeSeries`, `drawBars`, `drawRateTile`.
- Port: the bar height for interval k is `diff(CUM{r}(:, idx)) ./ diff(E{r})`.

### E. Unobserved and partial intervals (about 30 lines)

Marks intervals where a node was missing from the log (gray) or where only
some of its PIDs were present (light blue), instead of showing them as flat.

- Source: `nBr` and `cover` in `nodeSeries`; the `unobs` / `part` / `full`
  split in `drawRateTile`; the NaN handling in the capacity stack.
- Port: track per PID which intervals lie between two of its sightings. This
  brings NaN back into `RATE`, so the capacity plot's `area` call must fill or
  break at NaN (the old `drawBand` did this).

### F. Lifetime-average line (about 15 lines)

Dashed line per rate tile: the ps `%CPU` of the node's PIDs / 100, which is
their average rate since launch.

- Source: `life` in `nodeSeries`; the dashed `plot` in `drawRateTile`.
- Prerequisite for G.

### G. Ratio heatmap, `session_<label>_ratio.png` (about 45 lines, needs F)

Rows = nodes, columns = time, colour = current rate / lifetime average on a
log2 scale from 1/4x (blue) to 4x (red). Hard to interpret, because the
lifetime average includes the startup burst.

- Source: section "6. session_<label>_ratio.png".

### H. Session-mean bar panel on the capacity plot (about 30 lines)

A narrow panel right of the stack: one horizontal bar per node with its mean
share of the rover over the session, a plus or minus 1 s per PID error bar,
and the ROS2 total. The console summary table already prints these numbers.

- Source: the "right: session means" part of section 5. The refined diamonds
  on the bars need A.

### I. "Rest of ROS2" layer and ROS2 total line on the capacity plot (about 15 lines)

Makes the capacity plot honour `nodeFilter`: selected nodes in colour, all
other ROS2 nodes lumped into one gray layer under them, and a line for the
ROS2 total.

- Source: the `if ~isempty(sfx)` branch and the `rosTot` line in section 5.

### J. `plotsToMake` name list with validation (about 20 lines)

Select plots by a cell array of names, with `'all'` and an error that lists
valid names on a typo, instead of the `want.*` flags.

- Source: the "what to make" section.

### K. Theme-aware colours (about 20 lines)

Detects MATLAB's dark theme and uses White and Yellow there, Tomato and Olive
in the light theme, plus black or white ink for lines that must contrast.

- Source: the "style" section (`isDark`, `sty`).

### L. Support for older `.mat` files without `ncoll` (1 line)

- Source: the `isfield(M0, 'ncoll')` line in the load section.

### New ideas, not in the old script

These have no source to port; design them when asked.

- **Memory plots.** `data{r}` already carries `rss_kb` per sighting: RSS over
  time per node, and a stacked RSS plot per session.
- **Session summary bar chart.** One figure per run with each node's mean % of
  rover, replacing the console table for reports.
- **Cross-run comparison.** One bar group per node, one bar per run, of mean
  CPU rate, to compare experiments.
- **Finer data at the source.** Have the logger record `utime + stime` ticks
  from `/proc/<pid>/stat` (10 ms). This makes add-back A unnecessary.
