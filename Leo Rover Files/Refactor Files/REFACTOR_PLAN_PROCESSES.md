# Refactor prompt: a simple CPU pipeline

> **Status:** this refactor was finished on December 24, 2026. This file is kept as a record, and for the list of plots to add later. File paths are relative to `Process CPU Pipeline/`, not to this folder.

This file is a prompt for an agent. Rewrite this pipeline so that one short MATLAB script reads a robot log (`.csv`) and saves the plots.

[REFACTOR_PLAN_TOPICS.md](REFACTOR_PLAN_TOPICS.md) is the matching prompt for the topic pipeline. The two scripts should look alike: same section order, same variable style, same plot style.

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
| `plotRos2Procs.m` | Move the old one, then write a new one. Aim for about 90 lines, 120 at most, including comments |
| `README.md` | Move the old one, then write a new one. One page |
| `read_proc_csv.py`, `Workspace/` | Move. No longer needed, because MATLAB reads the `.csv` directly |
| `Data Files/` | Do not change |
| `../../.gitignore` | Add `Leo Rover Files/*/Plots/`, if it is not there yet |
| `../../README.md` | Update every part that describes this pipeline, and add `Old Files/` to the repository layout |

Do not commit unless the user asks. When you do, include the moved files in `Old Files/`.

## Move the old files first

Before writing anything new, move the old files to `../Old Files/Process CPU Pipeline/`, so they stay in the repo as a reference. Use `git mv`, so git records them as moved. Move these together:

- `plotRos2Procs.m`
- `read_proc_csv.py`
- `README.md`
- `Workspace/`

Rules for the move:

- Keep the file names and the `Workspace/` folder as they are. The old scripts look for `Workspace/` next to themselves, so they still work after the move.
- Do not change the old files, and do not move `Data Files/`.
- If `../Old Files/Process CPU Pipeline/` already has files in it, stop and ask instead of overwriting them.
- Keep `Old Files/` in the repo. Do not add it to `.gitignore`.
- The new `plotRos2Procs.m` and `README.md` must not depend on anything in `Old Files`.

## Input

The logger writes two files at the same time. Both have the same columns, and the script needs both:

| File | Lists | Used for |
|---|---|---|
| `proc_by_cpu_*.csv` | The 40 processes using the most CPU | The plots |
| `proc_by_mem_*.csv` | The 40 processes using the most memory | Finding parent processes that are missing from the first file |

Each file has one row per process per snapshot, with a snapshot about every 3 seconds. The script uses these columns:

| Column | Meaning |
|---|---|
| `timestamp` | Time of the snapshot |
| `pid` | Process ID, a number that identifies one running process |
| `ppid` | Parent process ID: the `pid` of the process that started this one |
| `time` | Total CPU time the process has used since it launched, in whole seconds |
| `comm` | Short command name, cut to 15 characters |
| `args` | Command line. Used only to label the plots |

## The script

Settings go at the top and are the only lines a user edits:

```matlab
csvFile     = fullfile('Data Files', '12-15-2026', 'proc_by_cpu_20261215_143210.csv');
plotsFolder = 'Plots';
barSeconds  = 15;    % length of time covered by each bar
```

Then five steps, each under its own `%%` heading. The code below was tested on the logs in `Data Files/`. Use it, and add comments that explain why each step is needed.

**1. Read the log.**

```matlab
log = readtable(csvFile, 'TextType', 'string', 'Delimiter', ',');
snapshots = unique(log.timestamp);
time = seconds(snapshots - snapshots(1));
```

**2. Find the ROS2 processes from their parents.** Do not search the command lines for ROS2 folder names, as the old Python script did. Use the parent process IDs instead.

`ros2 launch` and `ros2 run` both appear in the log as a process called `ros2`, and that process is the parent of every node it starts. So start from the `ros2` processes, then collect their children, their children's children, and so on until no more are found:

```matlab
% Every process in either log, with its parent
memoryLog = readtable(strrep(csvFile, '_cpu_', '_mem_'), 'TextType', 'string', 'Delimiter', ',');
columns = ["pid", "ppid", "comm"];
family = unique([log(:, columns); memoryLog(:, columns)]);

rosPids = unique(family.pid(family.comm == "ros2"));
if isempty(rosPids)
    error('No ROS2 processes found in %s', csvFile)
end
count = 0;
while numel(rosPids) > count
    count = numel(rosPids);
    children = family.pid(ismember(family.ppid, rosPids));
    rosPids = union(rosPids, children);
end
log = log(ismember(log.pid, rosPids), :);
```

For example, in the 12-15-2026 log:

```text
ros2 (650)
├── robot_state_publisher (809)
├── imu_filter (816)
└── ... 9 more nodes
ros2 (651)                  only in the memory log
└── micro_ros_agent (754)
ros2 (3519)
├── map_server (3522)
└── ... 11 more nodes
```

Three points need a comment:

- The memory log is needed because a `ros2` process uses almost no CPU once its nodes are running, so it can drop out of the CPU log. Without the memory log, `micro_ros_agent` would be missed in the 12-15-2026 data. Only the family tree uses the memory log; all CPU times come from the CPU log.
- The numbers alone cannot show which parent is ROS2, so the search starts from the exact name `ros2`. That is the only name the search uses.
- The loop stops when a pass finds nothing new. In the logs so far, every node is a direct child of a `ros2` process, but the loop also finds nodes started through another script.

Then label the processes for the plots. The label must come from `args`, because `comm` is cut to 15 characters and is just `python3` for many nodes. Take the text after the last `/`, up to the next space:

```matlab
log = log(~contains(log.args, "<defunct>"), :);
log.name = regexprep(log.args, '^.*/([^/\s]+).*$', '$1');
names = unique(log.name);
```

`<defunct>` marks a process that has finished but is still listed. Its command line is gone, so without the first line it would show up as an extra process with a wrong name.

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
   1. Copy the `proc_by_cpu_*.csv` file and its matching `proc_by_mem_*.csv` file into the same folder in `Data Files`.
   2. Open `plotRos2Procs.m` in MATLAB.
   3. Set `csvFile` to the path of the `proc_by_cpu_*.csv` file.
   4. Click **Run**. If MATLAB asks, choose **Change Folder**.
   5. Open the plots in `Plots/<csv file name>/`.
3. What each of the three plots shows and how to read it.
4. Limits of the data:
   - CPU time is logged in whole seconds, so one second of CPU time in a 15-second bar has a height of 0.067. Small processes look blocky. Longer bars are smoother.
   - Only the top 40 processes are logged. A process missing from a snapshot is drawn as using no CPU.
   - A last block shorter than `barSeconds` is not drawn as a bar.
   - Only nodes started with `ros2 launch` or `ros2 run` are found. A node started directly, such as `python3 my_node.py`, has a terminal as its parent and is left out. So is a node whose `ros2` process is in neither log.
5. Fixes for the likely errors: CPU file not found, matching memory file not found, and no ROS2 processes in the log.
6. One line saying that other plots that could be added are described in `../Refactor Files/REFACTOR_PLAN_PROCESSES.md`.

## Checks

Run the script from `Process CPU Pipeline/` with `matlab -batch "plotRos2Procs" > output.txt 2>&1`. Do not pipe the output to another command such as `tail`, because it can hang after MATLAB finishes. Delete `output.txt` afterwards.

1. `12-15-2026/proc_by_cpu_20261215_143210.csv` gives 25 processes and 51 plots. The old script found 26. The extra one, `_local_setup_util.py`, is a setup helper run by a terminal, not a node, so it should now be gone.
2. `08-12-2026/proc_by_cpu_20260812_133251.csv` gives 13 processes and 27 plots.
3. The last cumulative value matches this table:

   | Log | Process | CPU time (s) |
   |---|---|---|
   | 12-15-2026 | `micro_ros_agent` (parent only in the memory log) | 30 |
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
