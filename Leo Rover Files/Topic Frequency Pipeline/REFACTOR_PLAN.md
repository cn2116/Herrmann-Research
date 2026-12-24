# Refactor prompt: a simple topic rate pipeline

This file is a prompt for an agent. Rewrite this pipeline so that one short MATLAB script reads a topic data set and saves the plots. It must read both formats we have: `.csv` logs from the robot, and folders of `ros2 topic hz` text logs.

`../Process CPU Pipeline/REFACTOR_PLAN.md` is the matching prompt for the CPU pipeline. The two scripts should look alike: same section order, same variable style, same plot style.

## Goals

1. **Easy to understand.** Someone with a few months of Python and MATLAB experience can understand every line after 30 minutes of study.
2. **Easy to use.** Going from a `.csv` file or a folder of text logs to finished plots takes 10 steps or fewer.
3. **Only two kinds of plot**, listed below.

When simplicity and a feature conflict, choose simplicity. Do not carry over anything from the old script that this file does not ask for. In particular, drop the jitter, period, message count, traffic share and run comparison plots, the simulation speed correction, the statistics tables and `summary.csv`.

## Plots

For each data set, save these in `Plots/<data set name>/`:

| File | Shows | Type |
|---|---|---|
| `<topic>_rate.png` | Publishing rate of one topic over time, in Hz | Bar chart |
| `all_rates.png` | The rate charts of all topics in the data set, one small tile each | Bar charts |

- Each tile in `all_rates.png` has its own y-axis range, because rates run from under 1 Hz to over 1000 Hz.
- Topics that never published get no plot. Print their names instead.
- Every plot has a title, axis labels with units, and a white background.

## Files

| File | Change |
|---|---|
| `plotRos2Hz.m` | Rewrite. Aim for about 90 lines, 130 at most, including comments |
| `README.md` | Rewrite. One page |
| `read_hz_logs.py`, `Workspace/` | Delete once the new script passes the checks. MATLAB reads both formats directly |
| `Data Files/` | Do not change |
| `../../.gitignore` | Add `Leo Rover Files/*/Plots/` if it is not there yet |
| `../../README.md` | Update every part that describes this pipeline |

The old version stays in git at commit `d78169e`. Do not commit unless the user asks.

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

## The script

Settings go at the top and are the only lines a user edits:

```matlab
% A .csv file, or a folder of hz_*.log files
dataSet     = fullfile('Data Files', '12-15-2026', 'topic_rates_20261215_143242.csv');
plotsFolder = 'Plots';
```

Then three steps, each under its own `%%` heading, and two functions at the end of the file. The code below was tested on all the data in this folder. Use it, and add comments that explain why each step is needed.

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

**3. Draw and save the plots.** Use `bar(rows.time, rows.rate, 1)` for each topic and `tiledlayout(fig, 'flow')` for `all_rates.png`.

- Make one hidden figure with `figure('Visible', 'off')` and reuse it for every single-topic plot. Save with `saveas`. A new figure each time is about five times slower.
- Make the `all_rates.png` figure large (about 2000 x 1300). It can hold more than 50 topics, so use small tile titles: at font size 8 the longest names still run into each other, so try 6.
- Call `theme(fig, 'light')` on each figure. Without it, MATLAB's dark mode gives black images.
- Set `'Interpreter', 'none'` on titles, so underscores in names print correctly.
- For file names, remove the first `/` of the topic and change the others to `_`.
- Print how many plots were saved, and where.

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

Rewrite it as one page:

1. What the pipeline does, in two sentences.
2. The steps from data to plots, as a numbered list. This should be enough:
   1. Copy the `.csv` file, or the folder of `hz_*.log` files, into `Data Files`.
   2. Open `plotRos2Hz.m` in MATLAB.
   3. Set `dataSet` to the path of the file or folder.
   4. Click **Run**. If MATLAB asks, choose **Change Folder**.
   5. Open the plots in `Plots/<data set name>/`.
3. What each of the two plots shows and how to read it.
4. Limits of the data:
   - In text logs, each topic's time starts at its own first message, so times cannot be compared between topics. In `.csv` logs, all topics share one clock.
   - Text logs with more than 10000 messages show a running average, and their times are estimates.
   - Simulated rates depend on how fast the simulator ran.
5. Fixes for the likely errors: file not found, and no `hz_*.log` files in the folder (for example, when `dataSet` is set to `sim_study` instead of `sim_study/sim_moving`).

## Checks

Run the script from this folder with `matlab -batch "plotRos2Hz" > output.txt 2>&1`. Do not pipe the output to another command such as `tail`, because it can hang after MATLAB finishes. Delete `output.txt` afterwards.

1. Each data set gives these counts, and the number of plots is the number of published topics plus one:

   | Data set | Published | Silent |
   |---|---|---|
   | `12-15-2026/topic_rates_20261215_143242.csv` | 51 | 57 |
   | `sim_study/sim_moving` | 8 | 4 |
   | `sim_study/sim_stationary` | 7 | 5 |
   | `nav2_sim/moving_10s` | 34 | 57 |
   | `nav2_sim/robot_fixed` | 15 | 34 |
   | `nav2_sim/run_15s_0921` | 34 | 57 |

2. The highest rate of these topics matches, to the nearest 0.1 Hz:

   | Data set | Topic | Highest rate (Hz) |
   |---|---|---|
   | 12-15-2026 `.csv` | `/tf` | 125.7 |
   | 12-15-2026 `.csv` | `/imu/data` | 101.3 |
   | `sim_study/sim_moving` | `imu_data_raw` | 39.1 |
   | `sim_study/sim_stationary` | `clock` | 461.8 |

3. The two topics that fill the window look right: `cmd_vel` in `sim_study/sim_moving` stays between 1740 and 1800 Hz, and `local_costmap_costmap_raw` in `nav2_sim/robot_fixed` stays close to 1.7 to 2 Hz with no spikes.
4. Setting `dataSet` to `sim_study` stops with the "no `hz_*.log` files" error.
5. Open a single-topic plot and `all_rates.png` for one data set of each format, and confirm the text is readable and nothing overlaps.
6. Read the script as a beginner would. Simplify or explain any line that needs outside knowledge.

Report the old and new line counts, the results of these checks, and anything you could not check.
