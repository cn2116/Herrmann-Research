# Refactor prompt: a simple topic rate pipeline

> **Status:** this refactor was finished on December 24, 2026. This file is kept as a record, and for the list of plots to add later. The topic groups were added after the refactor, and this file was updated to match. File paths are relative to `Topic Frequency Pipeline/`, not to this folder.

This file is a prompt for an agent. Rewrite this pipeline so that one short MATLAB script reads a topic data set and saves the plots. It must read both formats we have: `.csv` logs from the robot, and folders of `ros2 topic hz` text logs.

[REFACTOR_PLAN_PROCESSES.md](REFACTOR_PLAN_PROCESSES.md) is the matching prompt for the CPU pipeline. The two scripts should look alike: same section order, same variable style, same plot style.

## Goals

1. **Easy to understand.** Someone with a few months of Python and MATLAB experience can understand every line after 30 minutes of study.
2. **Easy to use.** Going from a `.csv` file or a folder of text logs to finished plots takes 10 steps or fewer.
3. **Only two kinds of plot**, listed below. The plots being removed are described at the end of this file, so they can be added back later.

When simplicity and a feature conflict, choose simplicity. Do not carry over anything from the old script that this file does not ask for. In particular, drop the jitter, period, message count, traffic share and run comparison plots, the simulation speed correction, the statistics tables and `summary.csv`. Do not build anything from "Plots to add later" as part of this refactor.

## Plots

For each data set, save these in `Plots/<data set name>/`:

| File | Shows | Type |
|---|---|---|
| `<topic>_rate.png` | Publishing rate of one topic over time, in Hz | Bar chart |
| `Topic Groups/group_<name>.png` | The rate charts of related topics, one tile each. One figure per group in `topic_groups.csv` | Bar charts |

- Each tile in a group figure has its own y-axis range, because rates run from under 1 Hz to over 1000 Hz. All tiles have the same time range.
- A group with no topics in the data set gets no figure. Topics that are not in any group still get their own plot. Print their names, so they can be added to the list.
- Topics that never published get no plot. Print their names instead.
- Every plot has a title, axis labels with units, and a white background.

## Files

| File | Change |
|---|---|
| `plotRos2Hz.m` | Move the old one, then write a new one. Aim for about 120 lines, 150 at most, including comments |
| `topic_groups.csv` | New. The list of topic groups |
| `README.md` | Move the old one, then write a new one. One page |
| `read_hz_logs.py`, `Workspace/` | Move. No longer needed, because MATLAB reads both formats directly |
| `Data Files/` | Do not change |
| `../../.gitignore` | Add `Leo Rover Files/*/Plots/`, if it is not there yet |
| `../../README.md` | Update every part that describes this pipeline, and add `Old Files/` to the repository layout |

Do not commit unless the user asks. When you do, include the moved files in `Old Files/`.

## Move the old files first

Before writing anything new, move the old files to `../Old Files/Topic Frequency Pipeline/`, so they stay in the repo as a reference. Use `git mv`, so git records them as moved. Move these together:

- `plotRos2Hz.m`
- `read_hz_logs.py`
- `README.md`
- `Workspace/`

Rules for the move:

- Keep the file names and the `Workspace/` folder as they are. The old scripts look for `Workspace/` next to themselves, so they still work after the move.
- Do not change the old files, and do not move `Data Files/`.
- If `../Old Files/Topic Frequency Pipeline/` already has files in it, stop and ask instead of overwriting them.
- Keep `Old Files/` in the repo. Do not add it to `.gitignore`.
- The new `plotRos2Hz.m` and `README.md` must not depend on anything in `Old Files`.

## Input

**Format 1: a `topic_rates_*.csv` file.** One row per topic about every 3 seconds. The script uses these columns:

| Column | Meaning |
|---|---|
| `elapsed_s` | Seconds since the log started |
| `topic` | Topic name |
| `rate_hz` | Publishing rate since the previous row for that topic |

**Format 2: a folder of `hz_*.log` text files.** One file per topic, holding the output of `ros2 topic hz`. One folder is one data set. A report looks like this, and appears about once per second:

```text
average rate: 199.023
	min: 0.000s max: 0.015s std dev: 0.00194s window: 400
```

- `window` is the number of messages counted so far, up to a limit of 10000.
- `average rate` is the average over that whole window, **not** the rate during the last second.
- A file with no reports is a topic that never published. Files may also contain warnings, which can be ignored.

**The topic groups: `topic_groups.csv`.** One general list for every data set. Each row is one group:

| Column | Meaning |
|---|---|
| `name` | Group name, used for the figure title and file name |
| `pattern` | A regular expression that describes the topic names in the group. Names are written like `imu_data`, so one pattern works for both formats |

A topic goes in the first group it matches, so the order of the rows matters. `transition_event` is in the first row because `planner_server_transition_event` would also match `plan`.

## The script

Settings go at the top and are the only lines a user edits:

```matlab
% A .csv file, or a folder of hz_*.log files
dataSet     = fullfile('Data Files', '12-15-2026', 'topic_rates_20261215_143242.csv');
plotsFolder = 'Plots';
```

Then three steps, each under its own `%%` heading, and two functions at the end of the file. The code below was tested on all the data in `Data Files/`. Use it, and add comments that explain why each step is needed.

**1. Read the data.** Both functions return the same table, with columns `topic`, `time` and `rate`. Nothing after this step needs to know which format was used.

```matlab
if endsWith(dataSet, '.csv')
    data = readCsv(dataSet);
else
    data = readHzLogs(dataSet);
end
```

**2. Separate the silent topics.**

```matlab
topics = unique(data.topic(data.rate > 0));
silent = setdiff(unique(data.topic), topics);
```

**3. Draw and save the plots.** Use `bar(rows.time, rows.rate, 1)` for each topic and `tiledlayout(fig, 'flow')` for the group figures. Find the group of each topic first:

```matlab
groups = readtable('topic_groups.csv', 'TextType', 'string', 'Delimiter', ',', 'ReadVariableNames', true);
shortNames = replace(strip(topics, 'left', '/'), '/', '_');
group = strings(size(topics));    % "" means the topic is not in a group yet
for g = 1:height(groups)
    match = contains(shortNames, regexpPattern(groups.pattern(g)));
    group(match & group == "") = groups.name(g);
end
```

- Make one hidden figure with `figure('Visible', 'off')` and reuse it for every single-topic plot. Save with `saveas`. A new figure each time is about five times slower.
- Make each group figure about 1600 x 1000, with tile titles at font size 9. The largest group so far has 14 topics, and the longest names still fit.
- Call `theme(fig, 'light')` on each figure. Without it, MATLAB's dark mode gives black images.
- Set `'Interpreter', 'none'` on titles, so underscores in names print correctly.
- For file names, remove the first `/` of the topic and change the others to `_`.
- Print how many topics are in each group figure, and where the plots were saved.

**`readCsv(file)`** reads the file with `readtable` and keeps the three columns, renamed.

**`readHzLogs(folder)`** loops over the files from `dir(fullfile(folder, 'hz_*.log'))` and adds each topic's rows to the table. Stop with a clear error if there are none. For each file:

```matlab
text    = fileread(fullfile(folder, files(i).name));
average = str2double(regexp(text, '(?<=average rate: )\S+', 'match'))';
window  = str2double(regexp(text, '(?<=window: )\d+', 'match'))';
topic   = string(extractBetween(files(i).name, 'hz__', '.log'));
```

If `average` is empty, add one row with time 0 and rate 0, so the topic is reported as silent. Otherwise:

```matlab
time = window ./ average;                           % messages / rate = seconds
rate = diff([0; window]) ./ diff([0; time]);        % new messages / time between reports
if window(end) >= 10000
    step = median(diff(time(window < 10000)));      % usual time between reports
    time = step * (1:numel(window))';
    rate = average;
end
```

Three points need a comment:

- Dividing the new messages by the time between reports gives the rate during each report, instead of the average since the start.
- Once the window reaches 10000 it stops growing, so new messages can no longer be counted. For those topics, plot the printed average and estimate the times.
- The log file names have `_` in place of `/`, so the original topic name cannot be recovered exactly. Use the name as it appears in the file name, such as `imu_data_raw`.

## Style

- Use plain, full-word variable names.
- Write a short comment before each block that says what it does and why.
- Use only basic MATLAB: tables, loops, indexing and plotting. No toolboxes, classes, `cellfun`, nested functions or structs of options.
- Explain the two `regexp` patterns in words.
- Do not add settings, filters, options or fallbacks beyond those above.

## README

Write a new one-page README:

1. What the pipeline does, in two sentences.
2. The steps from data to plots, as a numbered list. This should be enough:
   1. Copy the `.csv` file, or the folder of `hz_*.log` files, into `Data Files`.
   2. Open `plotRos2Hz.m` in MATLAB.
   3. Set `dataSet` to the path of the file or folder.
   4. Click **Run**. If MATLAB asks, choose **Change Folder**.
   5. Open the plots in `Plots/<data set name>/`.
3. What each of the two plots shows and how to read it, and how to edit `topic_groups.csv`.
4. Limits of the data:
   - In text logs, each topic's time starts at its own first message, so times cannot be compared between topics. In `.csv` logs, all topics share one clock.
   - Text logs with more than 10000 messages show a running average, and their times are estimates.
   - Simulated rates depend on how fast the simulator ran.
5. Fixes for the likely errors: data file not found, `topic_groups.csv` not found, and no `hz_*.log` files in the folder (for example, when `dataSet` is set to `sim_study` instead of `sim_study/sim_moving`).
6. One line saying that other plots that could be added are described in `../Refactor Files/REFACTOR_PLAN_TOPICS.md`.

## Checks

Run the script from `Topic Frequency Pipeline/` with `matlab -batch "plotRos2Hz" > output.txt 2>&1`. Do not pipe the output to another command such as `tail`, because it can hang after MATLAB finishes. Delete `output.txt` afterwards.

1. Each data set gives these counts, and the number of plots is the number of published topics plus the number of groups. Every published topic is in a group:

   | Data set | Published | Silent | Groups |
   |---|---|---|---|
   | `12-15-2026/topic_rates_20261215_143242.csv` | 51 | 57 | 7 |
   | `sim_study/sim_moving` | 8 | 4 | 5 |
   | `sim_study/sim_stationary` | 7 | 5 | 4 |
   | `nav2_sim/moving_10s` | 34 | 57 | 8 |
   | `nav2_sim/robot_fixed` | 15 | 34 | 5 |
   | `nav2_sim/run_15s_0921` | 34 | 57 | 8 |

2. The highest rate of these topics matches, to the nearest 0.1 Hz:

   | Data set | Topic | Highest rate (Hz) |
   |---|---|---|
   | 12-15-2026 `.csv` | `/tf` | 125.7 |
   | 12-15-2026 `.csv` | `/imu/data` | 101.3 |
   | `sim_study/sim_moving` | `imu_data_raw` | 39.1 |
   | `sim_study/sim_stationary` | `clock` | 461.8 |

3. The two topics that fill the window look right: `cmd_vel` in `sim_study/sim_moving` stays between 1740 and 1800 Hz, and `local_costmap_costmap_raw` in `nav2_sim/robot_fixed` stays close to 1.7 to 2 Hz with no spikes.
4. Setting `dataSet` to `sim_study` stops with the "no `hz_*.log` files" error.
5. Open a single-topic plot and a group figure for one data set of each format, and confirm the text is readable and nothing overlaps.
6. Read the script as a beginner would. Simplify or explain any line that needs outside knowledge.
7. `../Old Files/Topic Frequency Pipeline/` holds all the old files, unchanged from commit `d78169e`.

Report the old and new line counts, the results of these checks, and anything you could not check.

## Plots to add later

The old script could make these, and the new one does not. **Skip this section during the refactor.** When the user asks for one, add only that one:

- Give it its own `%%` section in the script and its own entry in the README.
- Build it from the `data` table the new script already has. Do not paste in the old code, which is much more complex.
- For reference, the old code is in `plotRos2Hz.m` at commit `d78169e`, under the name given in each entry:

      git show "d78169e:Leo Rover Files/Topic Frequency Pipeline/plotRos2Hz.m"

Some plots need the shortest gap, longest gap and standard deviation of the time between messages. **Only the text logs have these** (`min`, `max` and `std dev`), so those plots cannot be made from a `.csv` log. To add one, read the three values in `readHzLogs` the same way as `window`. They describe the whole window so far, not just the last second.

### One topic

**Time between messages** (`<topic>_period.png`, text logs only)

- **Shows:** the average time between messages in milliseconds, a band of one standard deviation around it, and lines for the shortest and longest gaps.
- **Good for:** finding stalls and uneven publishing that an average rate hides.
- **How to build it:** the average is `1000 ./ average`; multiply the other values by 1000.
- **Old code:** `want.topicPeriod`

**Messages received** (`<topic>_messages.png`)

- **Shows:** the total number of messages received over time. The slope is the publishing rate, and a flat part means the topic stopped.
- **How to build it:** use the `total` column in a `.csv` log, or `window` in a text log. In text logs the count stops at 10000 and must be estimated after that.
- **Old code:** `want.topicCumulative`

### One data set

**Share of message traffic** (`share.png`)

- **Shows:** a bar for each topic with its percentage of all messages sent. A second panel adds the topics up by the part of the robot they belong to, such as cameras, IMU or navigation.
- **Good for:** finding which topics send the most messages. It counts messages, not bytes, so a camera image counts the same as a small status message.
- **How to build it:** average rate of each topic divided by the sum of all of them. For the second panel, use the `group` variable, which has the group of each topic from `topic_groups.csv`. The old script used its own list, `topicGroups`.
- **Old code:** `want.sessionTrafficShare`

**Average rate of every topic** (`summary.png`)

- **Shows:** one horizontal bar per topic with its average rate, fastest at the top, on a log scale. Silent topics are listed at the bottom.
- **Good for:** one simple overview figure for a report.
- **Old code:** `want.sessionSummary`

**Rate and regularity** (`jitter.png`, text logs only)

- **Shows:** one dot per topic. Left to right is the average rate, and bottom to top is how uneven the timing is (standard deviation divided by average gap, as a percentage). Larger dots had a longer stall, measured as the longest gap divided by the average gap.
- **Good for:** picking out topics that publish irregularly.
- **Old code:** `want.sessionJitterMap`

### Comparing data sets

These need two or more data sets. Read each one with `readCsv` or `readHzLogs`, then match the topics by name. Names only match between data sets of the same format, because `/imu/data` in a `.csv` log is `imu_data` in a text log.

**Rate comparison** (`compare_rates.png`)

- **Shows:** on the left, the average rate of each topic in every data set. On the right, the percentage change from a chosen baseline, such as the robot standing still.
- **Good for:** seeing which topics slow down when the robot moves.
- **Old code:** `want.trialCompare`

**Rate change heatmap** (`compare_ratio_heatmap.png`)

- **Shows:** one row per topic and one column per data set. The colour is the average rate divided by the baseline rate: red is faster, white is the same, blue is slower.
- **Good for:** the same question as the rate comparison, when there are many topics or data sets.
- **Old code:** `want.ratioHeatmap`

**Regularity comparison** (`compare_jitter.png`, text logs only)

- **Shows:** the unevenness and the longest stall of each topic, with one dot per data set.
- **Good for:** checking whether timing got worse even if the average rate did not change.
- **Old code:** `want.jitterCompare`

### Extras that are not plots

- **Simulation speed correction:** Gazebo often runs slower than real time, which lowers every simulated rate. The `/clock` topic publishes 1000 times per simulated second, so the simulation speed is the `/clock` rate divided by 1000. Dividing a topic's rate by that speed gives its rate in simulated time. Use this before comparing simulator runs. It does not apply to robot logs, or to topics not timed by the simulator, such as a `/cmd_vel` published from a terminal.
- **`summary.csv`:** a table with each topic's average rate, message count, timing statistics and warnings, plus significance tests between data sets.
