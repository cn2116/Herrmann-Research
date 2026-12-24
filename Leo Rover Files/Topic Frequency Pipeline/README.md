# Publishing rates of ROS2 topics

This pipeline reads a log of ROS2 topics and plots how often each topic published over time. One MATLAB script, `plotRos2Hz.m`, does everything.

You need MATLAB R2025a or newer. No toolboxes are needed.

## From data to plots

The script reads two formats: a `topic_rates_*.csv` file from the robot, or a folder of `hz_*.log` text files made with `ros2 topic hz`.

1. Copy the `.csv` file, or the folder of `hz_*.log` files, into `Data Files`.
2. Open `plotRos2Hz.m` in MATLAB.
3. Set `dataSet` to the path of the file or folder, for example one of these:

   ```matlab
   dataSet = fullfile('Data Files', '12-15-2026', 'topic_rates_20261215_143242.csv');
   dataSet = fullfile('Data Files', 'sim_study', 'sim_moving');
   ```

4. Click **Run**. If MATLAB asks, choose **Change Folder**.
5. Open the plots in `Plots/<data set name>/`.

A data set with 51 topics makes 52 plots and takes about a minute and a half.

## The plots

| File | Shows | How to read it |
|---|---|---|
| `<topic>_rate.png` | Publishing rate of one topic, in messages per second (Hz) | Each bar is one measurement: about 3 seconds in a `.csv` file, and usually about 1 second in a text log. A gap means nothing was published |
| `all_rates.png` | The rate charts of all topics | Each tile has its own y-axis, so check the numbers before comparing two topics |

Topics that never published get no plot. The script prints their names instead.

## Limits of the data

- In text logs, each topic's time starts at its own first message, so times cannot be compared between topics. In `.csv` logs, all topics share one clock.
- `ros2 topic hz` stops counting at 10000 messages. Topics that reach this limit show a running average instead, and their times are estimates.
- Simulated rates depend on how fast the simulator ran. A slow simulator lowers every rate.
- Text log file names use `_` in place of `/`, so `/imu/data_raw` is shown as `imu_data_raw`.

## If something goes wrong

| Problem | Fix |
|---|---|
| MATLAB cannot find the `.csv` file | Check `dataSet`, and check that MATLAB's current folder is this one |
| `No hz_*.log files found` | Set `dataSet` to the folder that holds the `.log` files, such as `sim_study/sim_moving` and not `sim_study`. Check the spelling too |

Other plots that could be added are described at the end of [REFACTOR_PLAN.md](REFACTOR_PLAN.md).
