# Leo Rover ROS2 topic publishing frequency: from hz logs to plots

This folder turns the logs of `ros2 topic hz` (`hz_*.log`, one file per topic) into publishing-rate plots for every ROS2 topic. There are two steps: a Python prep step that reads the logs into a `.mat` file, and a MATLAB plot step that draws the figures. No code edits are needed for new logs; you only change settings at the top of the MATLAB script.

Folder layout (everything except the plots stays inside `Leo Rover Files\Topic Frequency Pipeline`; its sibling folder `Leo Rover Files\Process CPU Pipeline` holds the separate ps / CPU pipeline, with [its own README.md](../Process%20CPU%20Pipeline/README.md)):

```text
Data Files\           the hz_*.log files (inputs, never changed), one
                      subfolder per experiment, one per trial inside it
read_hz_logs.py       prep step (Python)
plotRos2Hz.m          plot step (MATLAB)
Workspace\<exp>.mat   written by the prep step
```

The plot step writes its output outside this folder, to:

```text
C:\Users\nidro\Desktop\CUA Folders\CUA--Fifth Semester, Junior\Research\Leo Rover Plots\Topic Rate Plots\

<exp>\                one folder per experiment:
  <topic>\              <topic>_rate.png, _period.png, _messages.png
                        (one folder per topic, e.g. imu_data_raw\)
  session_<label>\      session_<label>_rate.png, _share.png,
                        _summary.png, _jitter.png (one folder per run)
  comparison\           compare_rates.png, compare_ratio_heatmap.png,
                        compare_jitter.png (all runs together)
  summary.csv           the console tables, for Excel
```

`<exp>` is the experiment folder name, for example `sim_study`, so each experiment gets its own `.mat` and plot folder.

Data already included (from topic_hz_outputs.zip, Gazebo simulation):

| Folder | Original name | Logs |
|---|---|---|
| `Data Files\sim_study\sim_stationary\` | "Non-Moving (9-27)" | 12 |
| `Data Files\sim_study\sim_moving\` | "Moving (9-27)" | 12 |
| `Data Files\nav2_sim\robot_fixed\` | "Robot Fixed" | 49 (Nav2) |
| `Data Files\nav2_sim\moving_10s\` | "10s Duration While Moving" | 91 |
| `Data Files\nav2_sim\run_15s_0921\` | "15s Duration 9-21-26" | 91 |

The trial folders were renamed so the labels say what the run was (the prep step reads "stationary" / "moving" / "sim" from the folder name).

## Contents

1. [What you need](#1-what-you-need)
2. [Copy the data (subfolders vs. flat folders)](#2-copy-the-data-subfolders-vs-flat-folders)
3. [Prep step (Python)](#3-prep-step-python)
4. [Plot step (MATLAB)](#4-plot-step-matlab)
5. [Reading the plots](#5-reading-the-plots)
6. [Troubleshooting](#6-troubleshooting)
7. [Logger tips (future data collection)](#7-logger-tips-future-data-collection)
8. [Future work: cross-pipeline analysis (CPU vs. topic frequency)](#8-future-work-cross-pipeline-analysis-cpu-vs-topic-frequency)

## 1. What you need

1. Python 3. Check it from a terminal (PowerShell or Command Prompt):

   ```powershell
   python --version
   ```

2. The two Python packages the prep step uses (parsing itself needs only the standard library):

   ```powershell
   pip install numpy scipy
   ```

3. MATLAB (R2026b tested). No toolboxes are needed: the statistics (Welch's t-test, Mann-Whitney U test) and the colormaps are written in base MATLAB.

## 2. Copy the data (subfolders vs. flat folders)

A "run" is one capture session: the logger loops over `ros2 topic list` and runs `ros2 topic hz` on each topic for a fixed time (15 s by default), writing `hz_<topic with / replaced by _>.log`, for example `hz__clock.log`, `hz__imu_data_raw.log`, `hz__camera_image_raw.log`.

### Recommended: one subfolder per trial

1. Make a folder for the experiment inside `Data Files`, and inside it one subfolder per trial (run), named after what the run was:

   ```text
   Data Files\sim_study\sim_stationary\   hz__clock.log, hz__odom.log, ...
   Data Files\sim_study\sim_moving\       hz__clock.log, hz__odom.log, ...
   ```

2. Copy each trial's `hz_*.log` files into its subfolder. Keep the empty (0-byte) logs: they record which topics were silent.

The subfolder names become the run labels, sorted alphabetically. Words in the name set the run's source and condition ([section 3](#source-and-condition-guesses)), so names like `sim_moving`, `pi_stationary` or `jetson_drive_2` are best.

### Flat folder (all files in one folder)

You can also drop the logs straight into one folder, for example `Data Files\` or `Data Files\my_test\`:

- If no topic appears twice, the folder is one run, labelled with the folder name.

- If the same topic appears more than once, the files are split into runs by "copy slot". This happens when Windows or a browser saves a second download of the same file as `hz__clock (11).log` next to `hz__clock.log`. For every topic, the unsuffixed file goes to run 1, the copy with the lowest (N) to run 2, the next to run 3, and so on. The runs are labelled `<folder>_run1`, `<folder>_run2`, ...; name them with `--run-labels`, in that order:

  ```powershell
  python read_hz_logs.py "Data Files\my_test" --run-labels sim_moving,sim_stationary
  ```

  The prep step prints a note showing which suffixes went into which run:

  ```text
  note: my_test: 15 logs hold duplicate topics, so they were split into
        2 runs by copy slot (unsuffixed = run1, then ascending (N)):
      run1: 8 logs [unsuffixed]
      run2: 7 logs [(6), (7), (8), (9), (10), (11), (12)]
  ```

**Caveat:** the slot rule only works when every trial is complete and the copies were downloaded in trial order. If a trial is missing some topics, or there are 3+ trials, a topic's (N) numbers can shift and a file can land in the wrong run. Use one subfolder per trial whenever you can.

### Optional `meta.txt`

A plain text file in a trial folder with key=value lines overrides the guesses for that run:

```text
label=pi_drive_1
source=pi
condition=moving
```

## 3. Prep step (Python)

1. Open a terminal in `Leo Rover Files\Topic Frequency Pipeline`. In File Explorer you can click the address bar, type `powershell` and press Enter. Or cd to it from any terminal:

   ```powershell
   cd "C:\Users\nidro\Desktop\Herrmann-Research\Leo Rover Files\Topic Frequency Pipeline"
   ```

2. Run it on the experiment folder (subfolder mode):

   ```powershell
   python read_hz_logs.py "Data Files\sim_study"
   ```

   or on a flat folder (see [section 2](#flat-folder-all-files-in-one-folder)):

   ```powershell
   python read_hz_logs.py "Data Files\my_test" --run-labels sim_moving,sim_stationary
   ```

   You can also pass several trial folders, each one run, in the order given, or individual `.log` files (together one run):

   ```powershell
   python read_hz_logs.py "Data Files\sim_study\sim_stationary" "Data Files\sim_study\sim_moving" -o Workspace\sim_pair.mat
   ```

3. Check the summary. For `sim_study` it prints (shortened):

   ```text
   run 1: sim_moving  source=sim  condition=moving  8 active, 4 silent
     topics  (Data Files\sim_study\sim_moving)
     topic                reports  window    true Hz  notes
     /camera/camera_info       12     144      11.28
     /camera/image_raw         12     136      10.38
     /clock                    10    3802     361.37
     /cmd_vel                  13   10000    1765.28  SATURATED (window
       10000); rcl shutdown error
     /imu/data_raw             11     421      37.27  warning: not
       published yet at start
     /joint_states             13    4892     370.47
     /odom                     12      96       7.47
     /parameter_events          0       -       0.00  silent
     ...
   run 2: sim_stationary  source=sim  condition=stationary  7 active,
     5 silent topics  (Data Files\sim_study\sim_stationary)
     /clock                    13    5973     453.80
     /odom                     12     118       9.04
     ...

   2 run(s), 12 topics
   saved ...\Topic Frequency Pipeline\Workspace\sim_study.mat
   ```

   (Long lines are wrapped here; on screen each is one line.) "reports" is the number of once-a-second reports, "window" the final message count in hz's buffer, "true Hz" the run-wide average rate. The topic names are what you choose from for `topicFilter` in the plot step.

4. A `.mat` file now sits in `Workspace\`. Its name is printed on the last line.

### How a topic name is recovered from the file name

The logger replaced every `/` with `_`, so `/camera/camera_info` became `hz__camera_camera_info.log` and the split is ambiguous. The prep step uses, in order:

1. the exact name in a `WARNING: topic [/imu/data_raw] ...` line in that log,
2. the same warning from another run's log of that topic,
3. built-in namespaces (`/camera/`, `/imu/`, `/leo/`, `/global_costmap/`, `/local_costmap/`, `/mobile_base/sensors/`, `/diagnostics/` and the Nav2 `.../transition_event` tail).

Anything else keeps its underscores (`/joint_states`, `/cmd_vel`).

### Source and condition guesses

These are overridden by `meta.txt` or `--source`:

| Field | Value | Chosen when |
|---|---|---|
| source | `sim` | label has sim, gazebo or gz, or `/clock` is active |
| source | `jetson` | label has jetson |
| source | `pi` | label has the word pi, or rover, real, phys |
| condition | `stationary` | label has stat, fixed, idle or non-moving |
| condition | `moving` | label has mov, drive or vel, or (generic label) `/cmd_vel` is active |

### Options

Add them after the folder name:

| Option | Effect |
|---|---|
| `-o Workspace\my_name.mat` | save under another name |
| `--run-labels A,B,...` | one label per run, in run order |
| `--source sim\|pi\|jetson\|auto` | force the source of every run (default auto) |
| `--include REGEX` | keep only topics whose name matches REGEX |
| `--exclude REGEX` | drop topics whose name matches REGEX |
| `--drop-empty` | leave out silent (0-report) logs instead of keeping them as silent topics |

Example: only the camera and IMU topics, labelled as physical rover runs:

```powershell
python read_hz_logs.py "Data Files\pi_study" --include "camera|imu" --source pi
```

## 4. Plot step (MATLAB)

1. Start MATLAB and change to this folder, for example:

   ```matlab
   cd 'C:\Users\nidro\Desktop\Herrmann-Research\Leo Rover Files\Topic Frequency Pipeline'
   ```

2. Open `plotRos2Hz.m`. Under SETTINGS, set `matFile` to the file the prep step saved:

   ```matlab
   matFile = fullfile('Workspace', 'sim_study.mat');
   ```

3. Run it from the MATLAB command window:

   ```matlab
   plotRos2Hz
   ```

4. The PNGs appear in an `<exp>` folder, for example `sim_study\`, inside the plots folder set by `plotsDir`:

   ```text
   C:\Users\nidro\Desktop\CUA Folders\CUA--Fifth Semester, Junior\Research\Leo Rover Plots\Topic Rate Plots
   ```

   With the 7 default plots and `sim_study` that is 8 topic folders with 3 PNGs each, 2 session folders with 2 PNGs each, `comparison\` with 2 PNGs, and `summary.csv`. Re-running overwrites them. The console prints each run's RTF, a per-run topic table and the comparison table ([section 5](#summarycsv-and-the-console-statistics)).

### Choosing plots: `plotsToMake`

The `plotsToMake` list at the very top of the script picks the figures: delete a line or put `%` in front of it. `{'all'}` makes all 10. The 7 keys enabled by default:

| Key | File | Figures |
|---|---|---|
| `topicRate` | `<topic>_rate.png` | one per topic |
| `topicPeriod` | `<topic>_period.png` | one per topic |
| `topicCumulative` | `<topic>_messages.png` | one per topic |
| `sessionRateGrid` | `session_<label>_rate.png` | one per run |
| `sessionTrafficShare` | `session_<label>_share.png` | one per run |
| `trialCompare` | `comparison\compare_rates.png` | one |
| `ratioHeatmap` | `comparison\compare_ratio_heatmap.png` | one |

The 3 keys commented out by default (remove the `%` to turn them on):

| Key | File | Figures |
|---|---|---|
| `sessionSummary` | `session_<label>_summary.png` | one per run |
| `sessionJitterMap` | `session_<label>_jitter.png` | one per run |
| `jitterCompare` | `comparison\compare_jitter.png` | one |

The comparison plots need 2+ runs. With a single-run `.mat` they are skipped with a console note, except trialCompare and ratioHeatmap when `expectedHz` is set (the run is then compared to the expected rates).

### Settings

| Setting | Meaning |
|---|---|
| `matFile` | the `.mat` to plot (relative to this folder) |
| `plotsDir` | the folder all plots are saved under; change it if you move the plots or use another computer |
| `outDir` | `''` = `<plotsDir>\<matFile name>` |
| `saveFigures` | `false` = draw the figures but write no PNGs |
| `closeFigures` | `true` = close each figure after saving it (use it for experiments with dozens of topics, e.g. `nav2_sim`) |
| `exportSummaryCsv` | `false` = no `summary.csv` |
| `topicFilter` | plot only some topics ([details](#topicfilter)) |
| `excludeTopics` | topics dropped from every plot and table ([details](#excludetopics-and-shareexcludetopics)) |
| `shareExcludeTopics` | topics left out of sessionTrafficShare only ([details](#excludetopics-and-shareexcludetopics)) |
| `baselineRun` | the reference run for the comparisons ([details](#baselinerun)) |
| `simStepHz` | Gazebo's nominal physics step = `/clock` rate at real-time speed (1000 Hz) |
| `useSimNorm` | `true` = compute and show RTF-normalized (simulation-time) rates for sim runs with an active `/clock` ([see below](#gazebo-rtf--sim-time-normalization)) |
| `windowCap` | `ros2 topic hz`'s buffer size, 10000 unless the logger set `--window` |
| `expectedHz` | nominal rates ([details](#expectedhz)) |
| `topicGroups` | topic -> ROS2 node / subsystem table ([see below](#topics-vs-processes--nodes)) |

#### `topicFilter`

Plot only some topics; any part of the name, upper or lower case:

```matlab
topicFilter = {'/odom'};
topicFilter = {'camera'};      % both camera topics
topicFilter = {'imu', 'odom'};
```

Only those topics get per-topic plots; the session and comparison PNGs (and `summary.csv`) show only them and get a suffix: `_<topic>` for one topic (e.g. `session_sim_moving_rate_odom.png`) or `_selected` for several. sessionTrafficShare keeps the whole run, with the other topics merged into a gray "rest of ROS2 topics" bar. `{}` = all topics again.

#### `excludeTopics` and `shareExcludeTopics`

`excludeTopics` lists topics dropped from every plot and table (exact name):

```matlab
excludeTopics = {'/rosout', '/parameter_events'};
```

`shareExcludeTopics` lists topics left out of sessionTrafficShare only. `/clock` and a flooded `/cmd_vel` can be 80%+ of the traffic; leave them out to see the sensor traffic share:

```matlab
shareExcludeTopics = {'/clock', '/cmd_vel'};
```

#### `baselineRun`

The reference for trialCompare, ratioHeatmap and the comparison table. It can be:

- a run number (1, 2, ...),
- part of a run label or a run condition (`'stationary'`, the default, finds `sim_stationary` by label and `robot_fixed` by its condition), or
- `'expected'` (= `expectedHz`).

Text that matches nothing falls back to run 1 with a note.

#### `expectedHz`

Nominal rates, drawn as dotted green lines and usable as the baseline. Empty by default. Either form works:

```matlab
expectedHz = {'/odom', 20; '/imu/data_raw', 100;
              '/tf', 40; '/camera/image_raw', 30};
expectedHz = struct('odom', 20, 'imu_data_raw', 100);
```

(The struct form uses the topic's folder name.)

### Topics vs. processes / nodes

A ROS2 node is a process (or part of one) that does work, which the Process CPU Pipeline measures. A topic is a named channel that nodes publish messages on; this pipeline measures how often messages arrive on each channel. One node can publish many topics (Gazebo publishes `/clock`, `/joint_states`, `/imu/data_raw` and the camera topics), and a topic can have several publishers. `topicGroups` ties each topic to the node or subsystem behind it, so sessionTrafficShare and the tables can show traffic per subsystem:

```matlab
topicGroups = { ...
    '/clock',               'Sim Clock (Gazebo)'; ...
    '/imu/data_raw',        'IMU / Sensing'; ...
    'costmap',              'Nav2 Costmaps'; ...
    };
```

Column 1 is an exact topic name or a piece of one (`'costmap'` matches every costmap topic). An exact name wins; otherwise the first row whose text is part of the topic name is used. Topics that match nothing go to `'Other'`. For a new topic, add a row; to find out which node publishes a topic, run on the rover:

```bash
ros2 topic info -v /imu/data_raw
```

The defaults cover the Leo Rover topics and the Nav2 stack (costmaps, lifecycle, AMCL, planning).

### Gazebo RTF / sim-time normalization

In Gazebo every simulated sensor is paced by simulation time. `/clock` publishes once per physics step, nominally `simStepHz` = 1000 times per simulated second. When the PC (or WSL) is busy, the simulation runs slower than real time: `/clock` arrives less often in wall-clock time, and every sensor slows down by the same factor, while its rate in simulation time is unchanged. The real-time factor (RTF) measures this:

```text
RTF      = measured /clock rate / simStepHz
sim_rate = wall_rate / RTF
```

Worked example (`sim_study`):

| Run | `/clock` | RTF | Note |
|---|---|---|---|
| `sim_stationary` | 453.80 Hz | 0.4538 | |
| `sim_moving` | 361.37 Hz | 0.3614 | cmd_vel flooded at `-r 2020` loaded the PC |

For `/odom`, that gives 9.04 Hz / 0.4538 = 19.9 Hz sim time when stationary, and 7.47 Hz / 0.3614 = 20.7 Hz sim time when moving. All topics:

| Topic | Stationary, wall (Hz) | Stationary, sim time (Hz) | Moving, wall (Hz) | Moving, sim time (Hz) |
|---|---:|---:|---:|---:|
| `/odom` | 9.04 | 19.9 | 7.47 | 20.7 |
| `/imu/data_raw` | 45.72 | 100.7 | 37.27 | 103.1 |
| `/tf` | 18.30 | 40.3 | 14.99 | 41.5 |
| `/camera/image_raw` | 13.61 | 30.0 | 10.38 | 28.7 |
| `/joint_states` | 455.58 | 1003.9 | 370.47 | 1025.2 |

So the raw wall-clock rates are about 18% lower while moving, but in simulation time both runs publish at the configured 20 / 100 / 40 / 30 / 1000 Hz: the drop is simulator slowdown, not a change in the rover's software. Physical rover runs (source pi or jetson) have no `/clock` and run in real time, so RTF = 1 and nothing changes.

Two cautions:

1. `/clock` is measured in its own ~15 s window, not at the same time as the other topics (capture is sequential), so RTF is an average over a different moment; small residuals of a few % are expected.
2. Only topics paced by the simulator should be normalized. A publisher driven by wall-clock time, such as `ros2 topic pub -r 2020 /cmd_vel`, is not slowed by Gazebo, so its "sim-time" value (4885 Hz for `/cmd_vel`) is meaningless; read its raw rate.

## 5. Reading the plots

Words used below:

| Word | Meaning |
|---|---|
| run | one capture session (one trial folder) |
| report | one "average rate:" line + its "min max std dev window" line, printed about once per second |
| window | the number of message intervals in hz's buffer. Until it holds 10000 the buffer keeps EVERY interval since the first message, so each report is a CUMULATIVE average from t = 0, not an independent 1 s sample |
| saturated | the window reached 10000 (or stopped growing): from then on each report is a rolling average over the last 10000 intervals only |
| tEst | estimated time since the topic's first message = window / average rate. This is exact while unsaturated (hz's average is window / sum of intervals). After saturation it advances by the median report spacing (1 s if there is none) |
| true rate | run-wide average: the final report's average if never saturated, else the mean of the saturated reports |
| steady rate | post-warmup rate = (window_end - window_1) / (tEst_end - tEst_1); it leaves out the start-up gap before the first report |
| CV | coefficient of variation of the message period = std dev / mean, in % (0 = perfectly regular) |
| stall factor | longest gap / mean period (1 = no stall; 4.6 = one gap 4.6 periods long) |
| bursty | min gap is 0 ms or under 10% of the mean period: messages arrive in back-to-back bursts |
| `<label>` | the run label, e.g. `sim_moving` |

**Why de-cumulate:** averaging the printed "average rate" lines over-weights the first seconds. In `sim_moving`, `/clock` had one 0.296 s stall at start-up: the mean of its 10 printed lines is 342.9 Hz, the final (true run-wide) average is 361.37 Hz, and the post-warmup steady rate is 372.75 Hz. The de-cumulated interval rate for report k is

```text
rate_k = (window_k - window_k-1) / (tEst_k - tEst_k-1)
```

which is the rate during that one ~1 s interval alone.

Topics are probed one after another, not at the same time. Every time axis is "estimated elapsed time in monitor window": t = 0 is the first message of THAT topic's capture, so times are never aligned across topics.

### topicRate

Default. `<topic>\<topic>_rate.png`, one tile per run

- Bars: the de-cumulated rate of each report interval; bar width = the interval, so bar area = messages received in it. The first bar (light blue) is report 1's cumulative average (there is no earlier report to subtract). Amber dashed bars = the window was saturated; the rolling average is shown, since those intervals cannot be de-cumulated.
- Orange line: the reported cumulative average, as printed by hz. It creeps towards the bars when start-up was slow (`sim_moving` `/clock`).
- Dashed line: the steady-state rate; dotted green: `expectedHz`, if set.
- All tiles share one y-axis so runs compare directly (capped at 2.5x the largest average so one spike cannot squash the rest). A run where the topic was logged but silent shows a "Silent (0 messages)" tile.
- Tile titles give the true and steady rates; for slowed sim runs the subtitle gives RTF and the simulation-time rate.

### topicPeriod

Default. `<topic>\<topic>_period.png`, one tile per run

- The time between messages, in ms, from hz's min / max / std dev: thick line = mean period 1000 / average rate, shaded band = +/-1 std dev (clipped at 0), green steps = shortest gap, orange steps = longest gap.
- Unsaturated, these are over every message so far, so one stall stays in the max line for the rest of the capture. Example: `/camera/image_raw` in `sim_moving` jumps from 196 ms to 447 ms at the second report (a 447 ms stall = 4.6x its 96 ms mean period); `sim_stationary` never exceeds 146 ms.
- A min of 0 ms means two messages arrived together (bursty delivery, e.g. `/clock` and `/joint_states` in simulation). Amber background = saturated (stats over the last 10000 intervals only). Negative intervals (a simulated clock jumping back) are drawn at 0.

### topicCumulative

Default. `<topic>\<topic>_messages.png`

- Messages received since the first message (window + 1) against tEst, one line per run on one axes; the slope is the rate, so a slower run is a flatter line.
- When the window saturates (x marker, "window saturates (10000)") the count is no longer printed; the line continues dashed as an estimate: rolling average x time step. Silent runs appear only in the legend.

### sessionRateGrid

Default. `session_<label>\session_<label>_rate.png`

- The topicRate tile for every active topic of one run, fastest first (4 columns; 6 for more than 16 topics). Title: `<topic> (<true rate> Hz, CV <cv>%)`.
- Each tile has its OWN y-axis: rates span over 2.5 orders of magnitude (7.5 Hz `/odom` to 1800 Hz `/cmd_vel`), so compare shapes here and absolute rates in trialCompare.

### sessionTrafficShare

Default. `session_<label>\session_<label>_share.png`

- Left: each active topic's true rate in messages per second and its % of the run's total published messages; right: the same summed per `topicGroups` group (ROS2 node / subsystem). Bar colours = group.
- Example: in `sim_moving` the flooded `/cmd_vel` is 68.5% of 2578.5 msgs/s, `/joint_states` 14.4%, `/clock` 14.0%, the IMU 1.4%. Use `shareExcludeTopics = {'/clock', '/cmd_vel'}` to see the sensor split.
- With `topicFilter` set, unselected topics are one gray "rest of ROS2 topics" bar, so the selection is shown against the whole run.
- The total adds rates measured in separate windows (sequential capture), so it is an estimate of the combined traffic, not a simultaneous count.

### sessionSummary

Optional, commented out by default. `session_<label>\session_<label>_summary.png`

- Every selected topic's true rate as a bar on a log10 Hz axis, fastest at the top; diamond = steady rate; text = rate and CV. Silent topics (0 Hz) are listed at the bottom in gray.
- If the run's RTF is not 1 (and `useSimNorm` is on), a second panel shows the RTF-normalized simulation-time rates, where Gazebo topics should sit at their configured rates.

### sessionJitterMap

Optional, commented out by default. `session_<label>\session_<label>_jitter.png`

- One dot per active topic: x = true rate (log Hz), y = period CV (log %), dot size and colour = stall factor. Dashed guides at CV 10% (steady), 50% (jittery) and 100% (bursty).
- Bottom-left = slow and regular (cameras, `/odom`); top-right = fast and bursty (`/clock`, `/joint_states` in simulation). A big dark dot is a topic that stalled at least once.

### trialCompare

Default. `comparison\compare_rates.png`

- Left: a dot per run per topic on a log10 Hz axis, topics sorted by the baseline run's rate; an x at the left edge = silent in that run; a green `|` = `expectedHz`.
- Right: % change of each run vs the baseline. Filled bars = raw wall-clock change; hollow diamonds = RTF-normalized simulation-time change (shown when any run has RTF not 1). "n/a" = no baseline rate (silent or missing in the baseline); a `>` marker = beyond the axis, with the real value printed.
- `sim_study`: the bars sit near -18% (-17% `/odom` ... -24% `/camera/image_raw`) while the diamonds sit near 0% (-4% ... +4%): the drop was the simulator slowing down.

### ratioHeatmap

Default. `comparison\compare_ratio_heatmap.png`

- Rows = topics (sorted by baseline rate), columns = runs, colour = log2(rate / baseline rate) from <=1/4x (dark blue) through 1x (white) to >=4x (dark red); the ratio is printed in each cell; "0 Hz" = silent in that run; gray = no log, or no baseline rate to divide by (e.g. `/cmd_vel` when the baseline is stationary).
- When the runs' RTFs differ there are two panels: raw wall-clock ratio and RTF-normalized simulation-time ratio. `sim_study`: 0.76-0.83x raw, 0.96-1.04x normalized.

### jitterCompare

Optional, commented out by default. `comparison\compare_jitter.png`

- Left: period CV (%) per topic, a dot per run (log scale; dashed lines at 10, 50, 100%). Right: stall factor per topic per run, with the longest gap in ms written next to each dot (dashed line at 1 = no stall).
- Use it to see whether a condition makes delivery less regular even when the average rate is unchanged.

### summary.csv and the console statistics

`summary.csv` (`<plotsDir>\<exp>\summary.csv`, or `summary_<topic>` / `_selected` with `topicFilter`) holds the same two tables the console prints.

**1. Per-run topic summary**

| Column | Meaning |
|---|---|
| Reports | number of reports |
| Messages | window + 1; "~" = estimated after saturation |
| True Hz, Steady Hz | the true and steady rates defined above |
| Sim-Time Hz | = True / RTF |
| Mean / Min / Max / Std | the period's statistics, in ms |
| CV % | coefficient of variation |
| Stall x | stall factor |
| Drift % | mean interval rate of the second half of the capture vs the first half; near 0 = converged |
| Flags | SAT = window saturated, WARN = "does not appear to be published yet" at start, RCL = rcl shutdown error printed, BURSTY, SILENT |

**2. Comparison vs baseline** (2+ runs, or `expectedHz`)

Raw Ratio and % Delta, RTF-Norm Ratio and % Delta, and three p-values per topic:

| p-value | Test |
|---|---|
| Welch p | Welch's two-sample t-test (unequal variances) on the de-cumulated interval rates of the two runs |
| Welch p (RTF-norm) | the same after dividing each run's intervals by its RTF |
| Mann-Whitney p | rank test on the same samples (no normality assumption) |

Samples are the unsaturated intervals after report 1 (about 10 per 15 s capture); "n run/base" gives the counts. Tests need 3+ intervals in both runs. Notes flag n<5 (low power) and saturation (only pre-saturation intervals are used, e.g. `/cmd_vel`). p < 0.05 means the rates differ by more than the interval-to-interval noise. With RTF normalization most `sim_study` topics still show small but significant differences (2-4%): `/clock` and each topic were measured at different moments, so RTF is not exactly the RTF the topic saw. Read the effect size (% Delta), not only the p-value.

## 6. Troubleshooting

### Empty (0-byte) logs or "silent" topics

Normal: latched or idle topics (`/tf_static`, `/robot_description`, `/parameter_events`, `/rosout`, `/cmd_vel` when nothing drives the rover) print nothing in 15 s. They are kept as silent topics (0 Hz) in the tables, sessionSummary and ratioHeatmap. `--drop-empty` leaves them out.

### `SATURATED (window 10000)` / amber bars / "~" message counts

The topic published more than 10000 messages during the capture (`/cmd_vel` at ~1770 Hz fills the buffer in ~5.6 s). After that, hz prints rolling averages: the true rate is their mean, interval rates cannot be de-cumulated, and message counts are estimates. Not an error; for exact numbers, raise the logger's `--window` ([section 7](#7-logger-tips-future-data-collection)).

### `note: ... hold duplicate topics, so they were split into N runs`

A flat folder had two copies of the same topic (e.g. `hz__clock.log` and `hz__clock (11).log`). Check that the listed suffix groups match your trials, name the runs with `--run-labels`, or better, move each trial into its own subfolder.

### `--run-labels has N label(s) but M run(s) were found`

Give exactly one label per run; the error lists the runs found.

### Physical rover runs: no `/clock`, RTF = 1

Expected: only a simulator publishes `/clock`. The console prints `RTF = 1 (no active /clock or not a sim run)` and the sim-time columns equal the raw ones. If a real run is labelled as sim (or vice versa), fix the folder name, add `meta.txt`, or use `--source`.

### A run's condition / source is "unknown"

The label has none of the keywords ([section 3](#source-and-condition-guesses)). Rename the folder or add `meta.txt`. It only affects RTF (sim/unknown runs with `/clock` are normalized) and the labels in the console.

### MATLAB: `topicFilter '...' matches no topic`

The error lists the available topic names; use part of one of them.

### MATLAB: `Unknown plot name(s)` / `plotsToMake is empty`

`plotsToMake` has a typo or is empty. The error lists the 10 valid names.

### MATLAB: `note: trialCompare skipped: the .mat holds only 1 run`

The comparison plots need 2+ runs (or `expectedHz` for trialCompare and ratioHeatmap). The other plots are still made.

### MATLAB: `note: baselineRun '...' matches no run label or condition; using run 1`

`baselineRun` is part of a label or a condition, e.g. `'stationary'`; check the run labels and conditions printed by the prep step.

### MATLAB: `Unable to find file or directory ... .mat`

`matFile` does not match the name the prep step printed. Relative paths are taken from this script's folder.

### `'python' is not recognized` / `'pip' is not recognized`

Python is not on the PATH. Try `py` instead of `python` (and `py -m pip install numpy scipy`), or reinstall Python from python.org with "Add python.exe to PATH" ticked.

### `read_hz_logs: needs numpy and scipy`

Run:

```powershell
pip install numpy scipy
```

## 7. Logger tips (future data collection)

These are notes for the bash logger on the rover / simulator PC; the pipeline reads today's logs as they are.

- Fix the `/cmd_vel` publish rate: the moving trial used `ros2 topic pub -r 2020 ...` (2020 messages per second), which floods the bus, saturates hz's buffer and slowed the simulator to RTF 0.36. `-r 20` (20 Hz) is a realistic teleop rate.

- Save a `meta.txt` in each trial folder as part of the logger run, so the run labels need no guessing:

  ```bash
  echo "label=pi_moving_1"  > meta.txt
  echo "source=pi"         >> meta.txt
  echo "condition=moving"  >> meta.txt
  ```

- Record who publishes each topic, to fill `topicGroups` and for the future CPU-vs-rate analysis:

  ```bash
  ros2 topic info -v "$topic" > "info_${topic//\//_}.txt"
  ```

- Size the hz window explicitly. The default `--window 10000` saturates for topics above ~670 Hz in a 15 s capture; for exact whole-run numbers use a window larger than rate x duration, e.g.

  ```bash
  ros2 topic hz --window 40000 "$topic"
  ```

- Have the logger write each trial into its own new folder (e.g. `hz_$(date +%Y%m%d_%H%M%S)/`). Then the files never need the flat-folder slot rule, and repeated downloads cannot get mixed up.

## 8. Future work: cross-pipeline analysis (CPU vs. topic frequency)

**Not implemented yet.** This describes plots to code once paired physical-rover runs exist, i.e. a ps log (Process CPU Pipeline) and an hz capture (this pipeline) recorded during the same session.

Inputs:

| File | Contents |
|---|---|
| `Process CPU Pipeline\Workspace\<exp>.mat` | per-node CPU (`nodes`, `data`) |
| `Topic Frequency Pipeline\Workspace\<exp>.mat` | per-topic rates (`topics`, `data`) |

Pairing: match runs by label (e.g. both labelled `pi_moving_1`), then map topics to nodes. `topicGroups` can be extended with a third column naming the publishing node, or the mapping can be read from the `ros2 topic info -v` files suggested in [section 7](#7-logger-tips-future-data-collection) (publisher node names per topic). The ps node names (e.g. imu_filter, odom_filter, robot_state_publisher, micro_ros_agent) are what the mapping must hit.

Planned plots:

1. Node CPU (%) vs. aggregate published message rate (msgs/s): one dot per node per run, x = sum of the true rates of the topics it publishes, y = its session mean CPU (% of one core, or % of the rover). Nodes far above the trend do heavy work per message (e.g. image processing); nodes on the right with low CPU are cheap high-frequency publishers (e.g. `/joint_states` relays).

2. Estimated CPU cost per message:

   ```text
   cost (ms CPU / message) = node CPU s per s / aggregate msgs per s x 1000
   ```

   as a bar chart per node and run, to show whether a condition (moving vs stationary, Pi vs Jetson) changes the cost of each message or only the number of messages.

Caveats to keep: CPU and hz are sampled differently (ps snapshots every ~3 s over the whole session vs. one ~15 s hz window per topic), so pair session means, not time series, unless the logger is changed to capture all topics at the same time.
