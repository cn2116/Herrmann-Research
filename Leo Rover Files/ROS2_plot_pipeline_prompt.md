# Prompt: build the Leo Rover ROS2 process-plot pipeline

Build the pipeline specified below in this folder (`Leo Rover Files`):
- a Python prep script, `read_proc_csv.py`
- a single plotting-only MATLAB script, `plotRos2Procs.m`, which starts with a `plotsToMake` list (with short comments for each plot type; the full explanations go in README.txt) that picks which figures a run makes
- a plain-text `README.txt`

Requirements:
- Put every file and every output inside `Leo Rover Files`. Don't write anything into the `MATLAB Code` folder.
- Don't reuse `processUtil2.m` or `runClankerPlots.m`. Use them only as a style reference for the figures: titles, palette, and the gray / light / blue bar scheme.
- After building, run the Verification steps at the end and report the results.

---

## Plan: ROS2 process plots from Leo Rover `proc_*` CSVs

## Context
Goal: a pipeline that can be reused. Any future Leo Rover `proc_by_cpu_*.csv`, or a folder of them, should go in and come out as plots, with no code edits. The plots follow the style of `MATLAB Code\ros process plots\Clanker Plots` (`<proc>_stair.png`, `<proc>_rate.png`), with three new statistics added:
- **share of the rover's CPU capacity**
- **sharper interval rates** recovered from `%CPU`
- **current vs. lifetime CPU ratio**

Everything lives in `Leo Rover Files`, and nothing is written into `MATLAB Code`. The MATLAB side is **one plotting script**. It does not reuse `processUtil2.m` or `runClankerPlots.m`, and it has none of their validation, audit, CSV-table or per-meter logic.

What the data looks like (`Data Files\proc_by_cpu_20260812_133251.csv`):
- `ps` snapshots every ~3 s, top 40 rows each
- columns `timestamp,pid,ppid,pcpu,pmem,rss_kb,vsz_kb,time,comm,args`
- `time` = cumulative CPU in whole seconds
- `pcpu` = `ps` %CPU, which is the **lifetime average** (CPU time ÷ age × 100), with 0.1 resolution
- `comm` is cut to 15 characters, and Python nodes all show as `python3`, so the node name has to come from `args`

13 ROS2 nodes are in the Pi file. All ROS2 together use 0.364 CPU s/s, which is 9.1% of 4 cores. The Jetson files contain no ROS processes.

Split: Python parses and filters the CSVs into a `.mat`, and MATLAB plots.

## Layout (all inside `Leo Rover Files`)
```
Leo Rover Files\
  Data Files\                 inputs (unchanged)
  read_proc_csv.py            Python prep
  plotRos2Procs.m             MATLAB plotting script
  README.txt                  step-by-step: CSV -> plots (plain text)
  Workspace\<exp>.mat         prep output
  Plots\<exp>\                <node>_stair.png, <node>_rate.png,
                              session_<label>_stair.png, session_<label>_rate.png,
                              session_<label>_capacity.png, session_<label>_ratio.png
```
`<exp>` defaults to the first input file's date-time stamp (for example `20260812_133251`), so each experiment gets its own folder.

## 1. `read_proc_csv.py`
Usage: `python read_proc_csv.py <csv-or-folder> [...] [-o Workspace\<exp>.mat] [--merge-mem] [--all-procs] [--include REGEX] [--exclude REGEX]`
Needs `pip install numpy scipy`; only the standard library `csv` module is used for parsing.

- **Inputs:** a folder expands to its `proc_by_cpu_*.csv` and `proc_jetson_cpu_*.csv` files, sorted by filename stamp. Each CSV is one run.
- **Device:** `pi` or `jetson`, taken from the filename.
- **Header check:** the script needs `timestamp,pid,pcpu,time,comm,args` and stops with a short message if any is missing.
- **Collections:** each unique `timestamp`, in order, is collection 1..N. `timedata(run, dc)` = seconds of day, zero-padded.
- **CPU time:** `time` is parsed as integer seconds or as `[DD-]HH:MM:SS`.
- **ROS2 filter:** keep rows whose `args` contains `/opt/ros/`, `install/` or `ros2_ws`, or whose `comm` starts with `micro_ros`. `--include` / `--exclude` override this, and `--all-procs` keeps every row. A run with no ROS2 rows is skipped with a printed note.
- **Non-ROS rows** (except the `ps` row itself) are kept in a separate `other{run}` = `[dc, cpu_s, pid, pcpu]`, for the "other, visible" capacity layer.
- **Node name** from `args`: the executable after `/lib/<pkg>/`, falling back to the last path's basename and then to `comm`.
- **`--merge-mem`:** add sightings from the matching `proc_by_mem_*` file (same timestamps), deduplicated on (timestamp, pid).
- **Saves:**
  - `labels`, `device` (cells)
  - `timedata`
  - `nodes` (cell of unique node names)
  - `data` (cell per run: M×6 double `[dc, cpu_s, pid, nodeIdx, pcpu, rss_kb]`)
  - `other` (cell per run)
- Prints one line per node: PIDs and sightings.

## 2. `plotRos2Procs.m` — plotting only
**Config at the top.** The first setting in the file, so it's easy to find, is the list of plots to make:
```matlab
% ---------------------------------------------------------------- PLOTS
% Which plots to make in this run. Delete or %-out a line to skip it;
% {'all'} makes every plot. Not case-sensitive. See README.txt,
% "READING THE PLOTS", for how to interpret each one.
plotsToMake = { ...
    'nodeStair'     % <node>_stair.png: cumulative CPU since first seen,
                    %   one line per run; slope = CPU load
    'nodeRate'      % <node>_rate.png: CPU s per s between snapshots, a tile
                    %   per run; bars = TIME, lines = refined from %CPU,
                    %   dashed = lifetime average
    'sessionStair'  % session_<label>_stair.png: nodeStair with all nodes
                    %   on one axes, one figure per run
    'sessionRate'   % session_<label>_rate.png: nodeRate layers, one tile
                    %   per node, sorted by total CPU
    'capacity'      % session_<label>_capacity.png: % of rover CPU (all
                    %   cores = 100%), stacked by node, + session means
    'ratio'         % session_<label>_ratio.png: heatmap of current rate /
                    %   lifetime average; red = busier, blue = quieter
    };
```
- Matching is case-insensitive.
- An unknown name stops the script with an error that lists the valid names.
- An empty list stops it with "nothing to plot".
- Only the selected plots are computed: for example, `refineCpu` isn't run if no selected plot uses the sharper rate. With only the stair plots selected, nothing refined is computed at all.

Other settings:
- `matFile`
- `outDir` (defaults to `Plots\<matFile name>`)
- `saveFigures = true`, which writes PNGs only
- `nCores = struct('pi',4,'jetson',6)` — check the Jetson model
- `smoothWin_s = 15`
- `nodeFilter = {}`: which nodes to plot.
  - `{}` = all nodes.
  - `{'micro_ros_agent'}` = that node only; several names are allowed.
  - Matching is a case-insensitive substring match against `nodes` (`contains(nodes, nodeFilter, 'IgnoreCase', true)`), so `'heading'` finds `heading_controller`.
  - If a name matches nothing, the script stops with an error that lists the available node names.

**Local functions** (short, at the end of the file):
- `nodeSeries(D, elapsed, idx)`, with the same definitions as the Clanker plots:
  - Per PID: CPU minus its first sighted `time`, held between sightings, summed over PIDs → staircase.
  - Rate: each PID's increment between its own consecutive sightings, spread over that gap, summed over PIDs.
  - `NaN` where no PID brackets the interval (unobserved).
  - `cover` = fraction of the node's PIDs that bracket each interval.
- `refineCpu(t, time_s, pcpu)`: the sharper CPU time for one PID.
  - Age at the first sighting `a`: each sighting k bounds it,
    `100·time_k/(pcpu_k+0.05) − t_k ≤ a ≤ 100·(time_k+1)/(pcpu_k−0.05) − t_k`.
    Intersect the bounds across all sightings and take the midpoint.
  - `cpu_k = pcpu_k·(a+t_k)/100`, with error `±(0.05·(a+t_k) + |pcpu_k|·Δa)/100`.
  - Returns cpu, error, a, and a count of sightings where `cpu_k` falls outside `[time_k, time_k+1)`; that count is printed to the console.
  - Rows with `pcpu = 0`, or an empty intersection, fall back to the `time`-based value, and the fallback is noted on the console.
- `drawBars` (patch) and `savePng` (`exportgraphics`, 200 dpi).

**Figures** (the `plotsToMake` key is in brackets):
1. **`<node>_stair.png` [`nodeStair`]:** one line per run, dots at sightings, the crimson / royal-blue / ... palette, and the existing stair-plot wording.
2. **`<node>_rate.png` [`nodeRate`]:** one tile per run.
   - Existing `time`-based bars: full = blue, partial = light blue, unobserved = gray at 35% opacity.
   - **Sharper rate:** a thin line per interval, plus a thick ~`smoothWin_s` moving average, with a shaded ±error band.
   - **Lifetime average:** a dashed line at `pcpu/100` (summed over PIDs), so the gap to the thick line shows current vs. lifetime.
   - Shared y-axis, rounded up to the next 0.1, minimum 0.5.
3. **`session_<label>_stair.png` [`sessionStair`]:** all nodes overlaid, with the legend outside on the east side.
4. **`session_<label>_rate.png` [`sessionRate`]:** one tile per node, sorted by total CPU, with the same layers as figure 2 and a shared y-axis.
5. **`session_<label>_capacity.png` [`capacity`]** (new):
   - **Left (~75% width):** a stacked area of each node's smoothed sharper rate × 100 / `nCores`, giving % of rover CPU.
     - A gray "other, visible (top-40)" layer goes on top, computed the same way from `other`.
     - A black ROS2-total line; gaps are left where intervals were unobserved.
     - y-axis 0–max (at least 25%), with a dashed 100% line if it falls in range.
   - **Right:** horizontal bars of each node's session-mean share, `(Δtime/Δt)/nCores×100`, sorted, with ±(1 s/Δt)/nCores×100 error bars. A "ROS2 total" bar goes at the top.
6. **`session_<label>_ratio.png` [`ratio`]** (new): a heatmap with nodes as rows and collection intervals as columns.
   - Colour = log2(smoothed sharper rate ÷ lifetime average), clipped to ±2, so ¼× to 4×.
   - Diverging blue–white–red colormap built inline: blue = quieter than its launch average, red = busier.
   - Unobserved intervals are gray (`AlphaData`), and the colorbar is labelled ¼×, ½×, 1×, 2×, 4×.

**Single-node mode** (when `nodeFilter` picks one or more nodes):
- Figures 1–2 are made only for the selected nodes.
- Figures 3, 4 and 6 include only the selected nodes, and their filenames get a suffix: `session_<label>_rate_<node>.png` for one node, or `_selected` for several.
- Figure 5 (capacity) still draws every ROS2 node as one gray "rest of ROS2" layer underneath, plus the "other, visible" layer. The selected node(s) are drawn in colour on top, so the capacity figure always shows the node's share against the whole rover. Its bar panel lists the selected node(s), "rest of ROS2" and "ROS2 total".
- The y-axis limit on the rate figures is taken from the selected nodes only, so a small node isn't squashed.
- The console prints which nodes were selected.
- `nodeFilter` and `plotsToMake` work together. For example, `nodeFilter = {'heading'}` with `plotsToMake = {'nodeRate','capacity'}` makes just `heading_controller_rate.png` and `session_<label>_capacity_heading_controller.png`.

The subtitles say:
- "TIME bars quantized to 1 s"
- "lines = rate refined from %CPU (±band)"
- "dashed = lifetime average (ps %CPU)"

## 3. `README.txt` (in `Leo Rover Files`)
A plain-text, step-by-step walkthrough from CSVs to plots, readable in Notepad:
- No Markdown syntax: section titles are in CAPITALS with a line of `=` underneath, steps are numbered `1.`, `2.`, ...
- Commands sit on their own lines, indented 4 spaces.
- Lines wrap at about 80 characters.

Contents:
1. **What you need:** Python 3 with `pip install numpy scipy`, and MATLAB (R2026b tested).
2. **Copy the data:** put the rover's `proc_by_cpu_*.csv` files (and optionally the `proc_by_mem_*` files) into `Data Files\`, or into a new subfolder per experiment.
3. **Prep step:** `python read_proc_csv.py "Data Files"`. The README includes a copy of the expected summary and says that a `.mat` appears in `Workspace\`. It also explains the options.
4. **Plot step:** in MATLAB, `cd` to `Leo Rover Files`, set `matFile` (and `nCores` if the hardware changed), and run `plotRos2Procs`. The PNGs appear in `Plots\<exp>\`.
   - For a single node, set `nodeFilter = {'micro_ros_agent'}`.
   - To choose which plots to make, edit the `plotsToMake` list at the top of the script: delete or comment out lines, or use `{'all'}`. The README lists the six keys and points to READING THE PLOTS for the detail.
   - The prep step prints the list of node names to choose from.
5. **READING THE PLOTS:** one subsection per `plotsToMake` key. Each one is headed with the key and its filename, and says whether the plot makes one figure per node or one per run ("run" = one CSV file, one logging session). Cover at least the following:
   - **nodeStair** (`<node>_stair.png`, one figure per node):
     - It shows the cumulative CPU time the node has used since it was first seen in the log, against elapsed time since the log started.
     - There is one line per run, with dots at each snapshot that listed the node, held flat in between.
     - The slope is how hard the node is working: steeper means more CPU.
     - Steps are 1 s tall because the log records CPU time in whole seconds.
     - "Since first sighting" means CPU used before logging started is left out.
   - **nodeRate** (`<node>_rate.png`, one figure per node, a tile per run):
     - It shows CPU rate in CPU seconds per elapsed second, where 1.0 = one full core, between consecutive snapshots.
     - Bars come from the whole-second TIME column, and bar area = CPU used. Full blue = all of the node's PIDs were seen; light blue = only some were; gray = not observed, which is different from zero.
     - The thin line is the sharper rate refined from %CPU. Its shaded band is the uncertainty from %CPU's 0.1 rounding, and the README explains in a few sentences how the refinement works: CPU time = %CPU × process age ÷ 100.
     - The thick line is a moving average over `smoothWin_s`.
     - The dashed line is the lifetime-average rate from `ps` %CPU. Thick line above dashed = busier now than its average since launch.
   - **sessionStair** (`session_<label>_stair.png`, one figure per run): the same quantity as nodeStair, but with every selected node on one set of axes, so you can see which nodes dominate CPU in that session.
   - **sessionRate** (`session_<label>_rate.png`, one figure per run): the same layers as nodeRate, one tile per node, sorted by total CPU, on a shared y-axis so the tiles can be compared directly.
   - **capacity** (`session_<label>_capacity.png`, one figure per run):
     - It shows the share of the rover's total CPU, where all `nCores` cores = 100%.
     - Left panel: stacked areas over time, one colour per node, plus a black ROS2-total line.
     - On top of the stack is a gray "other, visible" layer for non-ROS processes in the top 40. It is a lower bound, because smaller processes aren't logged.
     - Right panel: each node's average share for the session, with ± error bars from the 1 s TIME resolution.
     - With `nodeFilter` set, the other ROS2 nodes are merged into one gray "rest of ROS2" layer.
   - **ratio** (`session_<label>_ratio.png`, one figure per run):
     - A heatmap with nodes as rows and time as columns, showing current rate (the smoothed sharper rate) ÷ lifetime average, on a log scale from ¼× to 4×.
     - White = working at its usual level; red = busier than its average since launch; blue = quieter; gray = not observed.
     - A worked example: a node at 2× is using twice its long-run share right now.
6. **Troubleshooting:**
   - missing-column error
   - "no ROS2 processes" → a Jetson file, or `--include` is needed
   - refinement-outside-range warnings
   - `python` / `pip` not found
7. **Logger tips:** for finer data, log `etimes` (exact age, which removes the age fit), `nproc` (core count), or `utime+stime` from `/proc/<pid>/stat` (10 ms ticks).

## Verification
1. `python read_proc_csv.py "Data Files"`. Expect:
   - one Pi run with 41 collections
   - 13 nodes, each with 41 sightings
   - the Jetson files reported as having no ROS2 processes
2. In MATLAB, run `plotRos2Procs`. Expect `Plots\20260812_133251\` to hold 26 node PNGs and 4 session PNGs.
3. Spot-check the numbers:
   - micro_ros_agent's staircase should end at 11 s, and its bars × dt should sum to 11.
   - No gray intervals should appear.
   - The refinement range check should report 0 sightings outside the range (or only a few, each explained).
   - The fitted ages should be about 136–250 s, which matches 100·time/pcpu.
   - The capacity panel's ROS2 total mean should be about 9.1%, with micro_ros_agent and rosbridge at about 2.3% each.
   - The ratio heatmap should show micro_ros_agent and rosbridge above 1×, consistent with their `%CPU` rising 7.4→8.3 and 7.2→8.0.
4. Single-node mode:
   - `nodeFilter = {'heading'}` → only the heading_controller figures, plus capacity / ratio / session figures with the `_heading_controller` suffix. The capacity figure should show the node at about 1.0% against a gray "rest of ROS2" layer at about 8.1%.
   - `nodeFilter = {'nonexistent'}` → an error that lists the 13 node names.
5. `plotsToMake`:
   - `{'nodeRate'}` → only the 13 `<node>_rate.png` files.
   - `{'capacity','ratio'}` → only the 2 session PNGs, with no node PNGs.
   - `{'all'}` → the same output as the full list.
   - `{'nodeRate','typo'}` → an error that lists the 6 valid names.
6. Follow `README.txt` from scratch, word for word, and confirm each step matches.
7. Robustness checks:
   - a copy of the CSV with `time` written as `HH:MM:SS` and the rows shuffled → identical plots
   - a copy with one node's rows removed from a few snapshots → gray gaps appear in the right places
