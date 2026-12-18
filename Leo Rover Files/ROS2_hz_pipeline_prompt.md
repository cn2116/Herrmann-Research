# Prompt: reorganize `Leo Rover Files` and build the Leo Rover ROS2 topic publishing-frequency pipeline

Perform two tasks inside `C:\Users\nidro\Desktop\CUA Folders\CUA--Fifth Semester, Junior\Research\Leo Rover Files`:

1. **Split `Leo Rover Files` into two sibling subfolders** — one for the existing `.csv` process-CPU pipeline (`Process CPU Pipeline\`) and one for the new topic publishing-frequency pipeline (`Topic Frequency Pipeline\`) — and update any path/folder references in the moved `.csv` pipeline files so everything works cleanly from its new location.
2. **Build the topic publishing-frequency pipeline** inside `Topic Frequency Pipeline\`, matching the architecture, ergonomics, visual style, and commenting conventions of the `.csv` pipeline:
   - a Python prep script, `read_hz_logs.py`
   - a single plotting-only MATLAB script, `plotRos2Hz.m`, starting with a `plotsToMake` list (all 10 plot keys listed with short comments; **7 enabled by default**, 3 commented out by default; full descriptions in `README.txt`)
   - a plain-text `README.txt`

### Hard Constraints / Scope Boundaries
- Put every new file and output inside `Leo Rover Files\Topic Frequency Pipeline\`. Do not write anything outside `Leo Rover Files`.
- **Do NOT create or modify any bash logger script (`.sh`).** (Only include a short plain-text `LOGGER TIPS` section in `README.txt` for future reference.)
- **Do NOT implement cross-pipeline (CPU vs. topic frequency) code right now.** Only document the planned cross-pipeline plots in a `FUTURE WORK` section of `Topic Frequency Pipeline\README.txt` so they can be coded later once paired physical-rover runs exist.
- **No MATLAB toolboxes required.** All statistics (including Welch's t-test and Mann-Whitney U-test) and colormaps must be implemented in pure base MATLAB.
- **Commenting style:** Comment both `read_hz_logs.py` and `plotRos2Hz.m` thoroughly in the same style as `Process CPU Pipeline\read_proc_csv.py` and `Process CPU Pipeline\plotRos2Procs.m` (use them as live style references):
  - Module/script header docstring with usage, `.mat` schema or overview table, and a glossary of terms.
  - Right-aligned dashed section banners (`# ----------------...` in Python; `% ----------------...` and `%% ----------------...` in MATLAB).
  - Plain-English block comments and concise aligned inline comments explaining *why* (measurement mechanics, edge cases, math, plotting choices), not merely restating syntax.
  - Clear header comments on every local function.
- After building and reorganizing, run all Verification steps at the end and report the results.

---

## Step 0: Reorganize `Leo Rover Files` & Update `.csv` Pipeline Paths

Split the existing `Leo Rover Files` directory into two clean, self-contained subfolders:

```text
Leo Rover Files\
  ROS2_plot_pipeline_prompt.md         (keep at root or move into Process CPU Pipeline\)
  ROS2_hz_pipeline_prompt.md           (this prompt)

  Process CPU Pipeline\                (existing .csv pipeline, moved here)
    Data Files\                        (existing proc_*.csv logs)
    Workspace\                         (existing .mat files)
    Plots\                             (existing PNG outputs)
    read_proc_csv.py
    plotRos2Procs.m
    README.txt

  Topic Frequency Pipeline\            (new .log hz pipeline, built here)
    Data Files\                        (hz__*.log inputs: trial subfolders or flat folder)
    Workspace\                         (generated <exp>.mat files)
    Plots\                             (generated 200 DPI PNGs)
    read_hz_logs.py
    plotRos2Hz.m
    README.txt
```

### Required updates to the moved `.csv` pipeline (`Process CPU Pipeline\`)
1. Move `Data Files\`, `Workspace\`, `Plots\`, `read_proc_csv.py`, `plotRos2Procs.m`, and `README.txt` into `Process CPU Pipeline\`. Remove any stale `__pycache__\` folder.
2. Inspect `read_proc_csv.py`, `plotRos2Procs.m`, and `README.txt` for any path, folder-name, or command references pointing to `Leo Rover Files`:
   - `read_proc_csv.py` uses `HERE = os.path.dirname(os.path.abspath(__file__))` and `plotRos2Procs.m` uses `here = fileparts(mfilename('fullpath'))`, so relative paths automatically resolve to `Process CPU Pipeline\`, but audit all comments, docstrings, and default `matFile` paths and update any mention of `Leo Rover Files` where it refers to the pipeline folder.
   - Update `Process CPU Pipeline\README.txt` everywhere it references `Leo Rover Files` as the working folder — including the folder layout header, terminal instructions, example `saved ...` output path, troubleshooting `cd` hint, and the MATLAB `cd` example (`cd 'C:\Users\nidro\Desktop\CUA Folders\CUA--Fifth Semester, Junior\Research\Leo Rover Files\Process CPU Pipeline'`).
3. Re-verify `Process CPU Pipeline\` after moving (see Verification #1 below) to confirm nothing broke.

---

## Context: What the `ros2 topic hz` Data Looks Like

The input logs come from a bash loop that runs `ros2 topic hz "$topic"` for a fixed duration (default 15 s) on each topic returned by `ros2 topic list`, saving to `hz_${topic//\//_}.log` (which produces double-underscore names like `hz__clock.log`, `hz__odom.log`, `hz__imu_data_raw.log`, `hz__camera_camera_info.log`, `hz__camera_image_raw.log`, `hz__cmd_vel.log`, `hz__joint_states.log`, `hz__tf.log`).

### Key Measurement Mechanics (Must Be Handled Accurately)
1. **Cumulative / sliding-window averages (NOT independent 1-second samples):**
   - `ros2 topic hz` outputs pairs of lines roughly once per second:
     ```text
     average rate: 322.355
     	min: 0.000s max: 0.296s std dev: 0.01377s window: 747
     ```
   - Its rolling ring buffer holds up to `W_max = 10000` messages by default. For almost all topics in a 15 s capture, `window` never reaches 10,000, so every printed line is the **cumulative average from `t = 0` up to report `k`**.
   - Averaging all printed `average rate` lines overweights early seconds (for example, a single `0.296s` startup stall in `/clock` Trial 2 biases the naive line-mean down to 342.9 Hz even though the true run-wide average is the final line, 361.4 Hz, and the post-warmup steady-state rate is ~373 Hz).
   - **Exact de-cumulation (the `refineCpu` analogue):** Whenever `window_k < 10000` (unsaturated) and `window_k > window_{k-1}`, recover the estimated elapsed time and instantaneous per-interval publishing rate directly:
     - `T_k = window_k / avgRate_k`
     - `r_inst(k) = (window_k - window_{k-1}) / (T_k - T_{k-1})` for `k >= 2` (and `r_inst(1) = avgRate_1`)
     - Post-warmup steady-state rate: `r_ss = (window_end - window_1) / (T_end - T_1)`
   - **Window saturation (`window == 10000`):** High-rate topics (e.g., `/cmd_vel` at ~1780 Hz) hit `window: 10000` mid-run. Detect saturation (`window_k >= 10000` or `window_k <= window_{k-1}`), stop de-cumulating after saturation, advance `T_k` by the pre-saturation median `dT` (default `1.0 s` if saturated from report 1), report the rolling-window `avgRate_k` directly, and mark saturated intervals visually.
2. **Gazebo Real-Time Factor (RTF) vs. Physical Rover:**
   - In Gazebo simulation, sensor topics are paced by simulation time (`/clock`, nominally 1000 Hz physics step). If host/WSL load slows `/clock` (e.g., from 453.8 Hz stationary to 361.4 Hz when `/cmd_vel` was flooded at `-r 2020`), every simulated sensor topic slows down by the exact same ~18% wall-clock factor while its simulation-time rate stays unchanged (~1000 Hz `/joint_states`, 100 Hz `/imu/data_raw`, 40 Hz `/tf`, 30 Hz `/camera/*`, 20 Hz `/odom`).
   - Physical rover runs execute in real time (`RTF = 1.0`, no `/clock` topic). Supporting **RTF normalization** (`RTF = clockRate / simStepHz`, `simRate = wallRate / RTF`) cleanly separates simulator host slowdown from real sim-vs-real discrepancies.
3. **Sequential capture & wide dynamic range:**
   - Topics are probed sequentially (one after another), NOT simultaneously. Never imply synchronized wall-clock alignment across different topics; label time axes `"Estimated elapsed time in monitor window (s)"`.
   - Rates span >2.5 orders of magnitude (~7.5 Hz `/odom` to ~1,800 Hz `/cmd_vel`), so multi-topic grids MUST use per-topic auto-scaled y-axes and cross-topic overview plots MUST support log scales.
4. **Log noise & empty files:**
   - Logs may contain `WARNING: topic [/imu/data_raw] does not appear to be published yet` (skip as data, record `hadWarning = true`, and extract the exact canonical `/topic/name` from inside `[...]`) and `failed to shutdown: rcl_shutdown already called...` (skip as data, record `hadShutdownErr = true`).
   - Silent/latched topics (`/cmd_vel` when stationary, `/tf_static`, `/robot_description`, `/parameter_events`, `/rosout`) produce 0-byte or warning-only `.log` files. Preserve them explicitly as silent topics (`isSilent = true`, 0 reports) instead of crashing or dropping them.

---

## 1. `read_hz_logs.py` (in `Topic Frequency Pipeline\`)

### CLI Usage
```text
python read_hz_logs.py <folder-or-log> [...] [-o Workspace\<exp>.mat]
                       [--run-labels LABEL1,LABEL2,...]
                       [--source sim|pi|jetson|auto]
                       [--include REGEX] [--exclude REGEX]
                       [--drop-empty]
```
Needs `pip install numpy scipy` (standard library only for parsing; fail early with a friendly install message just like `read_proc_csv.py`).

### Input Modes (Both Subfolders and Flat Folders)
1. **Parent experiment folder with trial subfolders (recommended):** If an input folder contains immediate subdirectories that hold `hz_*.log` files (e.g., `Data Files\sim_study\sim_stationary\`, `sim_moving\`, `pi_stationary\`, `pi_moving\`), treat each immediate subdirectory as one run (sorted alphabetically, with `label` = subfolder name).
2. **Explicit trial folders:** Passing multiple trial folders on the command line treats each folder as one run in the order given (or sorted if a single parent folder was expanded).
3. **Flat folder support (single run OR mixed duplicate-numbered files):** If an input folder directly contains `hz_*.log` files (and no trial subfolders containing `hz_*.log` files):
   - Parse each file's canonical topic name after stripping any OS duplicate suffix such as ` (6)`, ` (12)`, or `(1)` before `.log`.
   - **No duplicate canonical topics:** Treat the flat folder as a single run (`label` = folder name, or `--run-labels` if provided).
   - **Duplicate canonical topics present** (e.g., browser/Windows downloads mixing an unsuffixed batch like `hz__clock.log` with a suffixed batch like `hz__clock (11).log`, `hz__odom (8).log`):
     - Automatically split into runs by copy slot: for each canonical topic, sort its files with unsuffixed = slot 0 (first run), then ascending numeric suffix `(N)` = slot 1, slot 2, etc.
     - Assign default labels `<folder>_run1`, `<folder>_run2`, ... unless `--run-labels` overrides them (e.g. `--run-labels sim_moving,sim_stationary`).
     - Print a clear console note explaining how flat-folder duplicates were grouped into runs and recommending one subfolder per trial for unambiguous multi-run experiments.
4. **Explicit `.log` files:** Passing individual `.log` files treats them as one run (or splits on duplicate canonical topics using the same slot rule).

### Parsing, Metadata & Canonical Topic Naming
- **Line-pair parser:** Use compiled regexes to parse `average rate:\s*([0-9.eE+-]+)` paired with `min:\s*([0-9.eE+-]+)s\s+max:\s*([0-9.eE+-]+)s\s+std dev:\s*([0-9.eE+-]+)s\s+window:\s*(\d+)`. Tolerate extra whitespace, Windows/Unix line endings, truncated trailing lines (if `kill` interrupted mid-print), `WARNING: topic [...]`, and `failed to shutdown:` lines.
- **Canonical topic name recovery:**
  1. If a `WARNING: topic [/camera/image_raw] ...` line is present in the log, take the exact topic string inside `[...]`.
  2. Otherwise strip `hz_` prefix, `.log` suffix, and any trailing ` (\d+)` duplicate suffix, then convert the safe name back to a clean `/topic` path using a small built-in known-namespace map (e.g., leading `_camera_` → `/camera/`, `_imu_` → `/imu/`, `_leo_` → `/leo/`, `_diagnostics` → `/diagnostics`, etc., keeping internal underscores intact like `/camera/camera_info`, `/camera/image_raw`, `/imu/data_raw`, `/joint_states`, `/cmd_vel`, `/tf_static`, `/parameter_events`, `/robot_description`).
  3. Normalize so every topic starts with `/`.
- **Run metadata inference:**
  - `source`: `'sim'` if run label contains `sim`/`gazebo`/`gz` OR if `/clock` is an active topic in the run; `'jetson'` if label contains `jetson`; `'pi'` if label contains `pi`/`rover`/`real`/`phys`; else `'unknown'` (overridable via `--source`).
  - `condition`: `'stationary'` if label contains `stat`/`fixed`/`idle`; `'moving'` if label contains `mov`/`drive`/`vel` (or `/cmd_vel` is active when label is generic); else `'unknown'`.
  - If an optional `meta.txt` (`key=value` lines like `label=`, `source=`, `condition=`) exists inside a trial folder, read it to override inferred values.
- **Filtering:** `--include REGEX` / `--exclude REGEX` filter on canonical topic name (applied cleanly before packing). By default keep empty/silent `.log` files (`isSilent = true`); `--drop-empty` omits them.

### `.mat` Output Contract (`Workspace\<exp>.mat`)
Default output: `Workspace\<name>.mat` next to `read_hz_logs.py` (where `<name>` comes from the parent experiment folder or first run label). Save with `savemat(..., do_compression=True)`:
- `labels` (`{nRuns x 1}` cellstr): run labels
- `source` (`{nRuns x 1}` cellstr): `'sim'`, `'pi'`, `'jetson'`, `'unknown'`
- `condition` (`{nRuns x 1}` cellstr): `'stationary'`, `'moving'`, `'unknown'`
- `folders` (`{nRuns x 1}` cellstr): source folder path/name per run
- `topics` (`{nTopics x 1}` cellstr): global sorted union of canonical topic names (case-insensitive sort)
- `data` (`{nRuns x nTopics}` cell): each cell holds an `M x 6` double matrix `[reportIdx, avgRate_hz, min_s, max_s, std_s, window]` (empty `0 x 6` double if silent or absent in that run)
- `present` (`[nRuns x nTopics]` double/logical): `1` if a `.log` file existed for `(run, topic)`, `0` if not
- `isSilent` (`[nRuns x nTopics]` double/logical): `1` if file existed but had 0 parsed rate reports
- `hadWarning` (`[nRuns x nTopics]` double/logical): `1` if a `WARNING: topic [...]` line appeared
- `hadShutdownErr` (`[nRuns x nTopics]` double/logical): `1` if `failed to shutdown` appeared
- `saturated` (`[nRuns x nTopics]` double/logical): `1` if `window` ever reached `>= 10000` (or stopped growing)
- `nReports` (`[nRuns x nTopics]` double): number of parsed report pairs `M`

### Console Summary
Print a clean, aligned summary per run (matching `read_proc_csv.py`'s style): run label, inferred `source`/`condition`, number of active vs. silent topics, and a table listing each topic's reports, final `window`, true run average (Hz), saturation flag, and warning/silent notes, ending with `saved <out>`.

---

## 2. `plotRos2Hz.m` (in `Topic Frequency Pipeline\`) — Plotting Only

### Top-of-File Configuration (`PLOTS` & `SETTINGS`)
First block in the file is `plotsToMake`, listing **all 10 valid plot keys** with short comments. **7 are enabled by default and 3 are commented out (`%`) by default:**

```matlab
% ---------------------------------------------------------------- PLOTS
% Which plots to make in this run. Delete or %-out a line to skip it;
% {'all'} makes all 10 plots. Not case-sensitive. See README.txt,
% "READING THE PLOTS", for how to interpret each one.
plotsToMake = { ...
    % --- Per-topic plots (Plots\<exp>\<topic>\) ---
    'topicRate'           % <topic>_rate.png: de-cumulated interval rate +
                          %   cumulative average rate, one tile per run
    'topicPeriod'         % <topic>_period.png: inter-message period (ms),
                          %   +/-1 std band, and min/max envelope, per run
    'topicCumulative'     % <topic>_messages.png: cumulative messages vs.
                          %   estimated elapsed time, one line per run
    % --- Per-run / session plots (Plots\<exp>\session_<label>\) ---
    'sessionRateGrid'     % session_<label>_rate.png: topicRate tiles for
                          %   every active topic in a run (per-topic y-axis)
    'sessionTrafficShare' % session_<label>_share.png: total msgs/s share by
                          %   topic and grouped by node/subsystem (topicGroups)
    % 'sessionSummary'    % session_<label>_summary.png: sorted log-Hz bar
                          %   chart of all topics (including silent 0 Hz)
    % 'sessionJitterMap'  % session_<label>_jitter.png: frequency (log Hz)
                          %   vs. jitter CV (%), sized/colored by stall factor
    % --- Cross-run comparison plots (Plots\<exp>\comparison\) ---
    'trialCompare'        % compare_rates.png: grouped log-Hz rates + % delta
                          %   vs. baseline (raw wall-clock & RTF-normalized)
    'ratioHeatmap'        % compare_ratio_heatmap.png: topics x runs heatmap
                          %   of log2(rate / baseline); red = faster, blue = slower
    % 'jitterCompare'     % compare_jitter.png: CV (%) and stall factor
                          %   (max/mean period) compared across runs
    };
```

Validation matches `plotRos2Procs.m`:
- Case-insensitive matching; `{'all'}` enables all 10 valid keys.
- Empty list throws `plotRos2Hz:nothingToPlot`; unknown name throws `plotRos2Hz:unknownPlot` listing all 10 valid names.
- Only compute what the requested plots need; if `nRuns < 2` and a cross-run plot (`trialCompare`, `ratioHeatmap`, `jitterCompare`) is enabled without `expectedHz` baseline, print a clear console note and skip gracefully instead of erroring.

Other `SETTINGS` at the top of `plotRos2Hz.m`:
- `matFile = fullfile('Workspace', '<exp>.mat');` (resolved relative to script folder `here`, just like `plotRos2Procs.m`)
- `outDir = '';` (`''` → `Plots\<matFile name>`)
- `saveFigures = true;` (200 DPI PNGs via `exportgraphics`)
- `exportSummaryCsv = true;` (writes `Plots\<exp>\summary.csv` alongside the console summary table)
- `topicFilter = {};` (case-insensitive substring match against `topics`, identical UX to `nodeFilter` in `plotRos2Procs.m`; adds `_<topic>` or `_selected` suffix to session/comparison filenames when active; throws a helpful error listing available topics if a filter matches nothing)
- `excludeTopics = {};` (optional topics to exclude from `sessionTrafficShare` sensor-share view or plots, e.g., `{'/clock'}` or `{'/cmd_vel'}` — `sessionTrafficShare` should also gracefully handle high-rate `/clock` or `/cmd_vel` dominance, e.g., via `shareExcludeTopics = {}` so users can inspect sensor traffic share with or without `/clock`/`/cmd_vel`)
- `baselineRun = 1;` (index or substring of the run label used as the reference in `trialCompare` and `ratioHeatmap`)
- `simStepHz = 1000;` (nominal Gazebo physics step rate in Hz for RTF calculation)
- `useSimNorm = true;` (compute and overlay/display RTF-normalized simulation-time rates whenever a `sim` run has an active `/clock` topic)
- `windowCap = 10000;` (`ros2 topic hz` default sliding window cap for saturation detection)
- `expectedHz = struct();` (optional nominal target rates per topic, e.g., struct/cell pairs mapping `'/odom' -> 20`, `'/imu/data_raw' -> 100`, `'/camera/image_raw' -> 30`, etc.; empty by default; if provided, drawn as reference lines and usable as baseline)
- `topicGroups`: configurable N×2 cell array mapping topic substrings/exact names to ROS2 node / subsystem groups (used in `sessionTrafficShare` and the summary tables), with sensible Leo Rover defaults:
  ```matlab
  topicGroups = { ...
      '/clock',               'Sim Clock (Gazebo)'; ...
      '/joint_states',        'Drive / Joints'; ...
      '/cmd_vel',             'Velocity Control'; ...
      '/imu/data_raw',        'IMU / Sensing'; ...
      '/odom',                'Odometry (odom_filter)'; ...
      '/tf',                  'TF / State (robot_state_pub + odom)'; ...
      '/tf_static',           'TF / State (robot_state_pub + odom)'; ...
      '/camera/image_raw',    'Camera / Vision'; ...
      '/camera/camera_info',  'Camera / Vision'; ...
      };
  ```
  (Any unmatched topic falls into `'Other'`.)

### Computation Layer (Local Functions at Bottom of `plotRos2Hz.m`)
1. `topicSeries(M, windowCap)`: computes per `(run, topic)`:
   - `avgRate`, `min_s`, `max_s`, `std_s`, `win`
   - Saturation detection: `satMask` where `win >= windowCap` or `diff(win) <= 0`
   - Estimated elapsed time `tEst`: `win ./ avgRate` while unsaturated; after saturation, step forward by the median pre-saturation `dT` (fallback `1.0 s`)
   - De-cumulated instantaneous interval rate `instRate`: `diff(win) ./ diff(tEst)` on unsaturated intervals (with interval 1 = `avgRate(1)`), and rolling `avgRate` on saturated intervals (flagged via `instSat`)
   - `trueRate`: final `avgRate(end)` for unsaturated runs; mean of saturated `avgRate` entries for saturated runs
   - `steadyRate`: `(win(end) - win(1)) / (tEst(end) - tEst(1))` if unsaturated with >= 2 reports (else `trueRate`), plus `instMean` and `instStd` over unsaturated de-cumulated intervals
   - `driftPct`: % change between mean of first half and second half of intervals (convergence check)
   - Timing-quality metrics (evaluated at final report): `meanPeriod_ms = 1000 / trueRate`, `minPeriod_ms`, `maxPeriod_ms`, `stdPeriod_ms`, `cvPct = std_s(end) * trueRate * 100`, `stallFactor = max_s(end) * trueRate`, `isBursty = (min_s(end) == 0) || (min_s(end) * trueRate < 0.1)`
2. **RTF normalization per run:** If `useSimNorm` is true and the run has an active `/clock` topic (and `source` is `'sim'` or `'unknown'`), compute `rtf(r) = clockTrueRate / simStepHz` (also print `rtf` to console); for physical runs (`'pi'`, `'jetson'`) or runs without `/clock`, `rtf(r) = 1.0`. Store `simRate = trueRate / rtf(r)` and `simSteadyRate = steadyRate / rtf(r)` for every topic in run `r`.
3. **Pure-MATLAB cross-run statistics (`welchTest`, `mannWhitneyU`):** When comparing a run against `baselineRun` on a topic with >= 3 unsaturated de-cumulated intervals in both runs, compute Welch's two-sample t-test p-value (using regularized incomplete beta `betainc`, which is built into base MATLAB — no Statistics Toolbox!) and Mann-Whitney U normal-approximation p-value, flagging `n < 5` or `saturated` caveats in the console/CSV summary.
4. **Console & CSV Summary:** Print a per-run table (Topic, Group, Reports, Messages, True Hz, Steady Hz, Sim-Time Hz, Mean/Min/Max/Std ms, CV%, Stall×, Drift%, Flags) and, when `nRuns >= 2`, a cross-run comparison table (Raw Ratio, % Delta, RTF-Norm Ratio, RTF-Norm % Delta, Welch p-value). Write the same tables to `Plots\<exp>\summary.csv` when `exportSummaryCsv = true`.

### Visual Style & Plot Specifications
Reuse `plotRos2Procs.m`'s theme detection (`isDark` probe), accessible color palette (with white/yellow light-theme swaps), `safeName`, `savePng` (200 DPI `exportgraphics`), clean subtitles explaining measurement caveats (sequential capture, de-cumulation, saturation, RTF), and `if batchStartupOptionUsed, close all force, end`.

1. **`topicRate` (`Plots\<exp>\<topic>\<topic>_rate.png`)** *(default ON)*:
   - One tile per run in which the topic is present (shared y-axis *across runs for this topic* so trials are directly comparable; silent runs display a clean `"Silent (0 messages)"` notice tile).
   - Bars or step plot for de-cumulated `instRate` (blue when unsaturated; distinct hatched/amber tint when window-saturated at 10,000), thick orange line for reported cumulative `avgRate`, dashed ink line for `steadyRate` (plus optional dotted green line if `expectedHz` is defined).
2. **`topicPeriod` (`Plots\<exp>\<topic>\<topic>_period.png`)** *(default ON)*:
   - One tile per run plotting inter-message period in **ms** vs. estimated elapsed time: solid line for cumulative mean period `1000 / avgRate`, shaded `+/-1 std dev` band (clipped at 0), step lines for `min` and `max` period (clearly exposing exact stall jumps like `/camera/image_raw` 196 ms → 447 ms, and `min = 0 ms` burstiness).
3. **`topicCumulative` (`Plots\<exp>\<topic>\<topic>_messages.png`)** *(default ON)*:
   - Single axes comparing all runs for that topic: cumulative message count `window` vs. estimated elapsed time `tEst`, one colored stair/marker line per run (slope = rate; annotate marker where `window` saturates at 10,000).
4. **`sessionRateGrid` (`Plots\<exp>\session_<label>\session_<label>_rate.png`)** *(default ON)*:
   - Tiled grid (up to 4 columns) of all active selected topics in one run, sorted descending by `trueRate`, using the `topicRate` layers with **per-topic auto-scaled y-axes** (so ~7 Hz `/odom` and ~450 Hz `/clock` are equally legible). Tile title shows `<topic> (<trueRate> Hz, CV <cv>%)`.
5. **`sessionTrafficShare` (`Plots\<exp>\session_<label>\session_<label>_share.png`)** *(default ON)*:
   - Two-panel figure (paralleling `capacity`):
     - **Left panel:** Horizontal sorted bars (or Pareto bar + cumulative % curve) showing each active topic's `trueRate` (msgs/s) and % share of total published message traffic in that run (respecting `shareExcludeTopics`, with subtitle noting any excluded high-rate topics like `/clock` or `/cmd_vel`, plus total msgs/s annotated).
     - **Right panel:** Aggregate message rate (msgs/s) and % share **grouped by `topicGroups`** (ROS2 node / subsystem), showing how message traffic is distributed across rover subsystems.
   - When `topicFilter` is active, merge unselected topics into a gray `"rest of ROS2 topics"` slice (just like `"rest of ROS2"` in `plotRos2Procs.m`'s `capacity` plot).
6. **`sessionSummary` (`Plots\<exp>\session_<label>\session_<label>_summary.png`)** *(default OFF — commented out in `plotsToMake`)*:
   - Horizontal sorted bar chart on a **log10 Hz** axis showing every topic's `trueRate` + steady-state diamond marker + `CV %` text label, with silent (0 Hz) topics explicitly listed at the bottom in gray. If `useSimNorm` and `RTF ~= 1`, add a second side-by-side panel (or overlaid hollow markers) for RTF-normalized sim-time Hz.
7. **`sessionJitterMap` (`Plots\<exp>\session_<label>\session_<label>_jitter.png`)** *(default OFF — commented out)*:
   - 2D scatter: X = `trueRate` (log Hz), Y = `CV (%)`, marker size and color = `stallFactor` (`max/mean`), with dashed quadrant guides at `CV = 10%` (steady), `50%` (jittery), `100%` (bursty) and non-overlapping topic text labels.
8. **`trialCompare` (`Plots\<exp>\comparison\compare_rates.png`)** *(default ON)*:
   - Two-panel figure comparing all runs:
     - **Left panel:** Grouped horizontal bars (or Cleveland dot plot) of `trueRate` across runs on a **log10 Hz** scale, sorted by baseline rate, marking silent topics explicitly.
     - **Right panel:** Percent change vs. `baselineRun` for every non-baseline run, showing **raw wall-clock % change** (filled bars/markers) alongside **RTF-normalized sim-time % change** (hollow/diamond markers) whenever `useSimNorm` is true and any run has `RTF ~= 1`.
9. **`ratioHeatmap` (`Plots\<exp>\comparison\compare_ratio_heatmap.png`)** *(default ON)*:
   - Heatmap (`pcolor` / `imagesc` with explicit gray `NaN` cells for silent/missing topics): rows = topics (sorted by baseline rate), columns = runs, color = `log2(rate / baselineRate)` clipped to `[-2, 2]` (`<= 1/4x` blue → `1x` white → `>= 4x` red), with overlaid numeric ratio text in each cell. When `useSimNorm` is true and runs differ in RTF, render two side-by-side panels: **Raw Wall-Clock Ratio** and **RTF-Normalized Sim-Time Ratio**.
10. **`jitterCompare` (`Plots\<exp>\comparison\compare_jitter.png`)** *(default OFF — commented out)*:
    - Two-panel grouped horizontal comparison across runs: left = `CV (%)`, right = worst-case stall factor `max/mean` (with max period in ms annotated).

---

## 3. `README.txt` (in `Topic Frequency Pipeline\`)

Write a plain-text, Notepad-friendly walkthrough matching `Process CPU Pipeline\README.txt` in tone and formatting:
- No Markdown syntax; section headers in ALL CAPS underlined with `=`; numbered steps `1.`, `2.`, ...; commands indented 4 spaces on their own lines; wrapped at ~80 characters.

Required sections:
1. **Overview & Folder Layout** (inside `Leo Rover Files\Topic Frequency Pipeline\`, noting its sibling `Process CPU Pipeline\`).
2. **WHAT YOU NEED:** Python 3, `pip install numpy scipy`, MATLAB (no toolboxes required).
3. **COPY THE DATA (SUBFOLDERS VS. FLAT FOLDERS):**
   - **Recommended (Subfolder per trial):** e.g., `Data Files\sim_study\sim_stationary\` and `Data Files\sim_study\sim_moving\`.
   - **Flat folder support:** Explain clearly how dropping mixed files (including Windows duplicate-numbered files like `hz__clock.log` and `hz__clock (11).log`) directly into `Data Files\` works, how `read_hz_logs.py` auto-splits unsuffixed vs. `(N)` copies into runs, how to name them cleanly with `--run-labels`, and the caveat that subfolders are strongly preferred for 3+ trials or ambiguous partial sets.
4. **PREP STEP (PYTHON):** Exact commands for subfolder mode and flat-folder mode, example console summary, and all CLI options (`-o`, `--run-labels`, `--source`, `--include`, `--exclude`, `--drop-empty`).
5. **PLOT STEP (MATLAB):** `cd` to `Leo Rover Files\Topic Frequency Pipeline`, editing `matFile`, `plotsToMake` (listing all 10 keys, clearly noting which **7 are enabled by default** and which **3 are commented out by default**), `topicFilter`, `baselineRun`, `simStepHz`, `useSimNorm`, `shareExcludeTopics`, `expectedHz`, and `topicGroups`.
   - Include a clear plain-text explanation of **Topics vs. Processes/Nodes** in ROS 2 and how to customize `topicGroups` for new topics.
   - Include a clear plain-text explanation of **Gazebo RTF / Sim-Time Normalization** (`RTF = /clock / simStepHz`, `sim_rate = wall_rate / RTF`) with a worked example from the stationary vs. moving simulation runs.
6. **READING THE PLOTS:** One dedicated subsection for **every one of the 10 `plotsToMake` keys** (marking each as `[default]` or `[optional, commented out by default]`), explaining its filename, layout, math (de-cumulation, window saturation at 10,000, CV, stall factor, burstiness, RTF normalization), and how to interpret it — plus a subsection explaining `summary.csv` and the Welch / Mann-Whitney console statistics.
7. **TROUBLESHOOTING:** Common issues (empty/silent logs, `window: 10000` saturation, flat-folder duplicate grouping warnings, missing `/clock` in physical rover runs, `topicFilter` no-match, unknown `plotsToMake` key, `python`/`pip` not on PATH).
8. **LOGGER TIPS (FUTURE DATA COLLECTION):** Plain-text tips only (do NOT write a `.sh` script): fixing `-r 2020` → `-r 20`, saving a small `meta.txt`, capturing `ros2 topic info -v` to auto-record publisher/subscriber nodes, and explicit `--window` sizing.
9. **FUTURE WORK: CROSS-PIPELINE ANALYSIS (CPU VS. TOPIC FREQUENCY):** Plain-text design description for future coding (explicitly noting it is NOT implemented yet): how `Process CPU Pipeline\Workspace\<exp>.mat` and `Topic Frequency Pipeline\Workspace\<exp>.mat` can later be paired on physical-rover runs via `topicGroups` (or `ros2 topic info -v`) to generate:
   - **Node CPU (%) vs. Aggregate Published Message Rate (msgs/s)** scatter plot (distinguishing high-frequency traffic load from heavy per-message computation),
   - **Estimated CPU Cost per Message** (`node CPU s/s / aggregate published msgs/s * 1000`, in ms of CPU per published message).

---

## Verification

Run every check below after completing Step 0 and building the new pipeline, and report the actual results:

1. **Moved CSV pipeline (`Process CPU Pipeline\`):**
   - Run `python read_proc_csv.py "Data Files"` inside `Process CPU Pipeline\` and confirm `Workspace\20260812_133251.mat` is written cleanly (1 Pi run, 41 collections, 13 nodes at `41/41`, Jetson skipped).
   - Run `plotRos2Procs` in MATLAB (`matlab -batch "plotRos2Procs"` from `Process CPU Pipeline\`) and confirm `Plots\20260812_133251\` contains the expected 26 node PNGs and 4 session PNGs with no errors.
2. **Prep step — Subfolder mode (`Topic Frequency Pipeline\`):**
   - Place the two trial sets in trial subfolders (e.g., `sim_stationary\` for the 7 `(6)`–`(12)` logs and `sim_moving\` for the 8 unsuffixed logs, plus at least one 0-byte silent log like `hz__tf_static.log` to test silent handling).
   - Run `python read_hz_logs.py "<experiment_folder>"`. Confirm:
     - 2 runs detected (`sim_stationary`, `sim_moving`), both inferred as `source = sim`.
     - Canonical topic names recovered cleanly (`/clock`, `/joint_states`, `/imu/data_raw`, `/tf`, `/camera/camera_info`, `/camera/image_raw`, `/odom`, `/cmd_vel`, plus silent topics).
     - `hadWarning = 1` on `/imu/data_raw` (moving) and `/camera/image_raw` (stationary); `hadShutdownErr = 1` and `saturated = 1` on `/cmd_vel` (moving).
     - Final-line true run rates match: Trial 1 `/clock` ~453.80 Hz, `/odom` ~9.04 Hz; Trial 2 `/clock` ~361.37 Hz, `/odom` ~7.47 Hz, `/cmd_vel` ~1767–1799 Hz.
3. **Prep step — Flat folder mode:**
   - Copy the mixed 15 files (8 unsuffixed + 7 `(6)`–`(12)` files) into a temporary flat folder and run `python read_hz_logs.py "<flat_folder>" --run-labels sim_moving,sim_stationary`.
   - Confirm it splits cleanly into 2 runs with identical parsed numbers to subfolder mode and prints the flat-folder grouping note.
4. **Plot step — Default 7 plots (`plotRos2Hz.m`):**
   - Run `plotRos2Hz` with default `plotsToMake`. Confirm ONLY the 7 default plot types are created (`topicRate`, `topicPeriod`, `topicCumulative`, `sessionRateGrid`, `sessionTrafficShare`, `trialCompare`, `ratioHeatmap`) plus `summary.csv`, and that none of the 3 commented-out plots (`sessionSummary`, `sessionJitterMap`, `jitterCompare`) are generated.
   - Spot-check printed metrics & figures:
     - `/clock` Trial 2 post-warmup steady-state rate is ~373 Hz (vs. 361.4 Hz run-wide, catching the 0.296 s initial stall).
     - `/camera/image_raw` Trial 2 shows max period `447 ms` (`stallFactor ~4.6x`).
     - RTF-normalized sim-time rates for both trials align near 1000 Hz (`/joint_states`), 100 Hz (`/imu/data_raw`), 40 Hz (`/tf`), 30 Hz (`/camera/*`), and 20 Hz (`/odom`), so `trialCompare` shows ~`-18%` raw wall-clock deltas collapsing near `0%` after RTF normalization.
5. **Plot step — `{'all'}`, filtering & error checks:**
   - `plotsToMake = {'all'}` generates all 10 plot types cleanly (including `sessionSummary`, `sessionJitterMap`, `jitterCompare`).
   - `topicFilter = {'camera'}` produces only `/camera/camera_info` and `/camera/image_raw` per-topic plots and suffixed `_selected` session/comparison plots (with `"rest of ROS2 topics"` preserved in `sessionTrafficShare`).
   - `topicFilter = {'nonexistent'}` raises an error listing available topics.
   - `plotsToMake = {'topicRate', 'typo'}` raises an error listing all 10 valid plot names.
   - Single-run `.mat` file runs without crashing on comparison plots (prints a skip note instead).
6. **README walkthrough:** Read both `Process CPU Pipeline\README.txt` and `Topic Frequency Pipeline\README.txt` end-to-end and verify every path, command, option, and plot description matches the implemented code.
