# Refactor prompt: a simple CPU pipeline

This file is a prompt for an agent. Rewrite this pipeline so that one short MATLAB script reads a robot log (`.csv`) and saves the plots.

`../Topic Frequency Pipeline/REFACTOR_PLAN.md` is the matching prompt for the topic pipeline. The two scripts should look alike: same section order, same variable style, same plot style.

## Goals

1. **Easy to understand.** Someone with a few months of Python and MATLAB experience can understand every line after 30 minutes of study.
2. **Easy to use.** Going from a `.csv` file to finished plots takes 10 steps or fewer.
3. **Only three kinds of plot**, listed below. The plots being removed are described at the end of this file, so they can be added back later.

When simplicity and a feature conflict, choose simplicity. Do not carry over anything from the old script that this file does not ask for, and do not build anything from "Plots to add later" as part of this refactor.

## Plots

For each log, save these in `Plots/<csv file name>/`:

| File | Shows | Type |
|---|---|---|
| `<process>_rate.png` | CPU rate of one process over time | Bar chart |
| `<process>_cumulative.png` | Total CPU time one process has used since the log started | Line |
| `all_rates.png` | The rate charts of all processes in the log, one small tile each | Bar charts |

- All tiles in `all_rates.png` share one y-axis range, so processes can be compared.
- Rates are in CPU seconds per second: 1 means one full core.
- Every plot has a title, axis labels with units, and a white background.

## Files

| File | Change |
|---|---|
| `plotRos2Procs.m` | Move the old one, then write a new one. Aim for about 80 lines, 110 at most, including comments |
| `README.md` | Move the old one, then write a new one. One page |
| `read_proc_csv.py`, `Workspace/` | Move. No longer needed, because MATLAB reads the `.csv` directly |
| `Data Files/` | Do not change |
| `../../.gitignore` | Add `Leo Rover Files/*/Plots/` and `Leo Rover Files/Old Files/`, if they are not there yet |
| `../../README.md` | Update every part that describes this pipeline |

The old code also stays in git at commit `d78169e`. Do not commit unless the user asks.

## Move the old files first

Before writing anything new, move the old files to `../Old Files/Process CPU Pipeline/`, so the user can keep them somewhere else as a reference. Move these together:

- `plotRos2Procs.m`
- `read_proc_csv.py`
- `README.md`
- `Workspace/`

Rules for the move:

- Keep the file names and the `Workspace/` folder as they are. The old scripts look for `Workspace/` next to themselves, so they still work after the move.
- Do not change the old files, and do not move `Data Files/` or this prompt.
- If `../Old Files/Process CPU Pipeline/` already has files in it, stop and ask instead of overwriting them.
- Add `Leo Rover Files/Old Files/` to `../../.gitignore`, so the user can move the folder off this computer without git noticing.
- The new `plotRos2Procs.m` and `README.md` must not depend on anything in `Old Files`.

## Input

A `proc_by_cpu_*.csv` log has one row per process per snapshot, with a snapshot about every 3 seconds. Only the top 40 processes by CPU are listed. The script uses these columns:

| Column | Meaning |
|---|---|
| `timestamp` | Time of the snapshot |
| `pid` | Process ID |
| `time` | Total CPU time the process has used since it launched, in whole seconds |
| `comm` | Short command name |
| `args` | Command line, which contains the full process name |

## The script

Settings go at the top and are the only lines a user edits:

```matlab
csvFile     = fullfile('Data Files', '12-15-2026', 'proc_by_cpu_20261215_143210.csv');
plotsFolder = 'Plots';
barSeconds  = 15;    % length of time covered by each bar
```

Then five steps, each under its own `%%` heading. The code below was tested on the logs in this folder. Use it, and add comments that explain why each step is needed.

**1. Read the log.**

```matlab
log = readtable(csvFile, 'TextType', 'string', 'Delimiter', ',');
snapshots = unique(log.timestamp);
time = seconds(snapshots - snapshots(1));
```

**2. Keep the ROS2 processes and name them.** The name is the text after the last `/` in the command line, up to the next space. Stop with a clear error if no ROS2 processes are found.

```matlab
isRos = contains(log.args, ["/opt/ros/", "install/", "ros2_ws"]) | startsWith(log.comm, "micro_ros");
log = log(isRos, :);
log.name = regexprep(log.args, '^.*/([^/\s]+).*$', '$1');
names = unique(log.name);
```

**3. Find the cumulative CPU time**, one row per snapshot and one column per process name.

```matlab
cpuTime = zeros(numel(snapshots), numel(names));
for pid = unique(log.pid)'
    rows = log(log.pid == pid, :);
    [~, when] = ismember(rows.timestamp, snapshots);
    used = zeros(numel(snapshots), 1);
    used(when) = rows.time - rows.time(1);
    used = cummax(used);
    column = names == rows.name(1);
    cpuTime(:, column) = cpuTime(:, column) + used;
end
```

Two points need a comment:

- `cummax` carries the last value forward when a process is missing from a snapshot or has stopped. This works because CPU time never goes down.
- The loop is over PIDs because one name can have several: a program may run more than once or be restarted. Their CPU times are added together.

**4. Find the CPU rate.** Each bar is the CPU time used in that block of time, divided by its length.

```matlab
edges = (0 : barSeconds : time(end))';
rate = diff(interp1(time, cpuTime, edges)) / barSeconds;
barTime = edges(1:end-1) + barSeconds / 2;
```

**5. Draw and save the plots.** Use `bar(barTime, rate(:, i), 1)` for rates, `plot` for cumulative time, and `tiledlayout(fig, 'flow')` for `all_rates.png`.

- Make one hidden figure with `figure('Visible', 'off')` and reuse it for every single-process plot. Save with `saveas`. A new figure each time is about five times slower.
- Call `theme(fig, 'light')` on each figure. Without it, MATLAB's dark mode gives black images.
- Set `'Interpreter', 'none'` on titles, so underscores in names print correctly.
- Print how many plots were saved, and where.

## Style

- Use plain, full-word variable names.
- Write a short comment before each block that says what it does and why.
- Use only basic MATLAB: tables, loops, indexing and plotting. No toolboxes, classes, `cellfun`, nested functions or structs of options.
- Do not add settings, filters, options or fallbacks beyond those above.

## README

Write a new one-page README:

1. What the pipeline does, in two sentences.
2. The steps from `.csv` to plots, as a numbered list. This should be enough:
   1. Copy the `.csv` file into `Data Files`.
   2. Open `plotRos2Procs.m` in MATLAB.
   3. Set `csvFile` to the file's path.
   4. Click **Run**. If MATLAB asks, choose **Change Folder**.
   5. Open the plots in `Plots/<csv file name>/`.
3. What each of the three plots shows and how to read it.
4. Limits of the data:
   - CPU time is logged in whole seconds, so one second of CPU time in a 15-second bar has a height of 0.067. Small processes look blocky. Longer bars are smoother.
   - Only the top 40 processes are logged. A process missing from a snapshot is drawn as using no CPU.
   - A last block shorter than `barSeconds` is not drawn as a bar.
5. Fixes for the likely errors: file not found, and no ROS2 processes in the log.
6. One line saying that other plots that could be added are described in `REFACTOR_PLAN.md`.

## Checks

Run the script from this folder with `matlab -batch "plotRos2Procs" > output.txt 2>&1`. Do not pipe the output to another command such as `tail`, because it can hang after MATLAB finishes. Delete `output.txt` afterwards.

1. `12-15-2026/proc_by_cpu_20261215_143210.csv` gives 26 processes and 53 plots.
2. `08-12-2026/proc_by_cpu_20260812_133251.csv` gives 13 processes and 27 plots.
3. The last cumulative value matches this table:

   | Log | Process | CPU time (s) |
   |---|---|---|
   | 12-15-2026 | `micro_ros_agent` | 30 |
   | 12-15-2026 | `odom_filter` | 20 |
   | 12-15-2026 | `lifecycle_manager` (4 PIDs) | 18 |
   | 12-15-2026 | `behavior_server` (2 PIDs) | 11 |
   | 08-12-2026 | `micro_ros_agent` | 11 |
   | 08-12-2026 | `heading_controller` | 5 |

4. In the 12-15-2026 log, the sum of a process's bars times `barSeconds` equals its last cumulative value.
5. `08-12-2026/proc_jetson_cpu_20260812_133237.csv` stops with the "no ROS2 processes" error.
6. Open one plot of each kind and confirm the text is readable and nothing overlaps.
7. Read the script as a beginner would. Simplify or explain any line that needs outside knowledge.
8. `../Old Files/Process CPU Pipeline/` holds all the old files, unchanged from commit `d78169e`.

Report the old and new line counts, the results of these checks, and anything you could not check.

## Plots to add later

The old script could make these, and the new one does not. **Skip this section during the refactor.** When the user asks for one, add only that one:

- Give it its own `%%` section in the script and its own entry in the README.
- Build it from the variables the new script already has. Do not paste in the old code, which is much more complex.
- For reference, the old code is in `plotRos2Procs.m` at commit `d78169e`, under the section named in each entry:

      git show "d78169e:Leo Rover Files/Process CPU Pipeline/plotRos2Procs.m"

### All processes on one cumulative plot

- **File:** `all_cumulative.png` (was `session_<label>_stair.png`)
- **Shows:** the cumulative CPU time of every process as lines on one set of axes, with a legend. The steepest line is the busiest process.
- **Good for:** seeing at a glance which processes use the most CPU time.
- **How to build it:** `plot(time, cpuTime)`, with the columns sorted by their last value, largest first.
- **Old code:** `want.sessionStair`, in section "3-6. per-run session figures".

### Share of the robot's total CPU

- **File:** `capacity.png` (was `session_<label>_capacity.png`)
- **Shows:** how much of the whole computer is in use over time, where 100% means every core is fully busy. Each process is one coloured layer, stacked on the others. A gray layer on top is all the non-ROS2 processes in the log.
- **Good for:** seeing how much CPU is left, and which processes take the largest share.
- **How to build it:** `rate * 100 / numberOfCores`, drawn as stacked bars. The Raspberry Pi has 4 cores. The old script assumed 6 for the Jetson, so check the model. For the gray layer, run step 3 on the non-ROS2 rows too, before they are removed in step 2.
- **Keep in mind:** the log lists only the top 40 processes, so the real total is a little higher.
- **Old extra:** a side panel with each process's average share over the whole log.
- **Old code:** `want.capacity`, in section "3-6. per-run session figures".

### Busier or quieter than usual

- **File:** `ratio.png` (was `session_<label>_ratio.png`)
- **Shows:** a heatmap with one row per process and time from left to right. The colour is the current CPU rate divided by that process's average since it launched: red is busier than usual, white is normal, blue is quieter.
- **Good for:** spotting when a process changes its behaviour, even if it uses little CPU.
- **How to build it:** the `pcpu` column is the average since launch, as a percentage of one core. Divide `rate` by `pcpu / 100`, and use a log colour scale from 1/4 to 4. If a name has several PIDs, add their `pcpu` values.
- **Keep in mind:** it is unreliable for small processes, because CPU time is in whole seconds and `pcpu` is rounded down to 0.1. The average also includes the busy period at launch.
- **Old code:** `want.ratio`, in section "3-6. per-run session figures".

### Extra detail on the rate charts

The old `<node>_rate.png` had more on it than bars. Each of these can be added alone:

- **Average since launch:** a dashed line at `pcpu / 100`, to compare the current rate with the usual one.
- **Missing data:** gray areas where a process was not in the top 40, instead of showing no CPU use.
- **Finer rate line:** a line with an error band that estimates CPU time to about 0.1 s by combining `time` and `pcpu`. This took about 150 lines of difficult code (`refineCpu` and `refinedRates`). Recording finer CPU times in the logger would be a better fix.
