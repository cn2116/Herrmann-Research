# Publishing rates of ROS2 topics

This pipeline reads a log of ROS2 topics and plots how often each topic published over time. One MATLAB script, `plotRos2Hz.m`, does everything. A list, `topic_groups.csv`, tells it which topics to plot together.

You need MATLAB R2025a or newer. No toolboxes are needed.

## From data to plots

The script reads two formats: a `topic_rates_*.csv` file from the robot, or a folder of `hz_*.log` text files made with `ros2 topic hz`.

1. Copy the `.csv` file into a date folder in `Data Files`, such as `12-15-2026`. Use the same folder name as the process log from the same recording. Copy a folder of `hz_*.log` files straight into `Data Files`.
2. Open `plotRos2Hz.m` in MATLAB.
3. Set `dataSet` to the path of the file or folder, for example one of these:

   ```matlab
   dataSet = fullfile('Data Files', '12-15-2026', 'topic_rates_20261215_143242.csv');
   dataSet = fullfile('Data Files', 'sim_study', 'sim_moving');
   ```

4. Click **Run**. If MATLAB asks, choose **Change Folder**.
5. Open the plots in `Plots/<data set name>/`.

The 12-15-2026 data set has 51 topics that published. It makes 58 plots, one per topic and one for each of 7 groups, and takes about a minute and a half.

## The plots

| File | Shows | How to read it |
|---|---|---|
| `<topic>_rate.png` | Publishing rate of one topic, in messages per second (Hz) | Each bar is one measurement: about 3 seconds in a `.csv` file, and usually about 1 second in a text log. A gap means nothing was published |
| `Topic Groups/group_<name>.png` | The rate charts of related topics, such as `group_Nav2_costmaps.png` | Each tile has its own y-axis, so check the numbers before comparing two topics. All tiles have the same time range |

All plots have the same time range. For a `.csv` file, 0 s is the first time in any process or topic log in the same date folder, so these plots line up with the process plots. `sharedTimeRange.m`, in the folder above, finds this range.

Topics that never published get no plot. The script prints their names instead.

## The topic groups

`topic_groups.csv` is a general list for robots that use Nav2. Each row has a group name and a pattern that describes the topic names in that group. The script compares the list with the topics it finds in the data set, and only makes a figure for the groups that have topics.

To change the groups, edit the list:

- **Names:** the patterns use `_` in place of `/`, without the first `/`. `/imu/data` is matched as `imu_data`.
- **Symbols:** `|` means "or", `^` means the start of the name, and `$` means the end. `(^|_)imu` finds `imu` only at the start of a word, so it does not match `simulation`.
- **Order:** a topic goes in the first group it matches, so the order of the rows matters. For example, `planner_server_transition_event` matches both `transition_event` and `plan`, and goes in the higher row.
- **Merging:** two rows with the same name share one figure.

A topic that matches no row is left out of the group figures but still gets its own plot. The script prints these names, so you can add them to the list.

## Limits of the data

- Keep only one recording in each date folder. For a second recording on the same day, use a new folder name in both pipelines, such as `12-15-2026 run 2`. Otherwise the time axis covers both recordings and the gap between them.
- Use the same date folder name in both pipelines. If the names do not match, the script gives no warning and uses only its own log's times, so the process and topic plots do not line up.
- Record the process and topic logs on the same computer. They are matched by clock time, so any difference between two computers' clocks becomes an error in the plots.
- In text logs, each topic's time starts at its own first message, so times cannot be compared between topics. They contain no clock times, so they cannot be lined up with the process plots either. Their plots still share one time range that starts at 0. In `.csv` logs, all topics share one clock.
- `ros2 topic hz` stops counting at 10000 messages. Topics that reach this limit show a running average instead, and their times are estimates.
- Simulated rates depend on how fast the simulator ran. A slow simulator lowers every rate.
- Text log file names use `_` in place of `/`, so `/imu/data_raw` is shown as `imu_data_raw`.

## If something goes wrong

| Problem | Fix |
|---|---|
| MATLAB cannot find the `.csv` file | Check `dataSet`, and check that MATLAB's current folder is this one |
| The time axis is much longer than the recording | The date folder holds more than one recording. Move the second one to its own folder in both pipelines |
| The process and topic plots do not line up | Check that both logs are in date folders with exactly the same name |
| MATLAB cannot find `topic_groups.csv` | Keep it in the same folder as the script, and check that this is MATLAB's current folder |
| `No hz_*.log files found` | Set `dataSet` to the folder that holds the `.log` files, such as `sim_study/sim_moving` and not `sim_study`. Check the spelling too |

Other plots that could be added are described at the end of [REFACTOR_PLAN_TOPICS.md](../Refactor%20Files/REFACTOR_PLAN_TOPICS.md).
