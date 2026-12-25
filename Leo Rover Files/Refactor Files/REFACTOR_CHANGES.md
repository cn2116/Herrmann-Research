# What changed in the pipeline refactor

On December 24, 2026, both Leo Rover pipelines were rewritten to be easier to understand and use. Each one is now a single MATLAB script that reads the raw logs and saves the plots. The instructions the refactor followed are in [REFACTOR_PLAN_PROCESSES.md](REFACTOR_PLAN_PROCESSES.md) for the CPU pipeline and [REFACTOR_PLAN_TOPICS.md](REFACTOR_PLAN_TOPICS.md) for the topic pipeline.

## Summary

| | Before | After |
|---|---|---|
| Steps from log to plots | Run a Python script, then set up and run a MATLAB script | Set one path and click Run |
| Files that hold data in between | `.mat` files in `Workspace/` | None |
| Software | Python, NumPy, SciPy and MATLAB | MATLAB R2025a or newer |
| CPU code | 1,083 lines (766 MATLAB, 317 Python) | 120 lines |
| Topic code | 1,855 lines (1,331 MATLAB, 524 Python) | 147 lines, and a list of topic groups (`topic_groups.csv`) |
| Kinds of plot | 6 for CPU, 10 for topics | 3 for CPU, 2 for topics |
| Where plots are saved | A folder on one person's computer | `Plots/` inside each pipeline, ignored by git |

## Both pipelines

- **Rates are bar charts.** Before, they were several layers of bars, lines and shaded bands.
- **Overview figures.** For CPU, `all_rates.png` has a small rate chart for every process in the log. For topics, there is one `group_<name>.png` for each group of related topics, in the `Topic Groups` folder.
- **Each run plots one data set.** Before, several runs could be combined and compared.
- **Fewer settings.** Filters, plot lists and other options are gone. The CPU script has three settings and the topic script has two.
- **White backgrounds.** Plots no longer change with MATLAB's dark mode.

## CPU pipeline

- **ROS2 processes are found by parent process ID.** The script starts from the `ros2` processes and follows the `ppid` column to everything they started. Before, it searched command lines for ROS2 folder names.
- **The memory log is now required.** A `ros2` process can use too little CPU to be in the CPU log, so the matching `proc_by_mem_*.csv` file is used to find missing parents.
- **One false match is gone.** The 12-15-2026 log now has 25 processes instead of 26, because `_local_setup_util.py` is a setup helper, not a node.
- **The rate is simpler.** Each bar is the CPU time used in 15 seconds, divided by 15. Before, the script estimated CPU time to a fraction of a second from the `%CPU` column. The new bars are easier to understand but less detailed for small processes.
- **Missing data looks different.** A process missing from a snapshot is drawn as using no CPU. Before, it was marked in gray.

## Topic pipeline

- **It reads the robot's `.csv` logs.** The 12-15-2026 topic data could not be plotted before.
- **It still reads `ros2 topic hz` text logs.** Set `dataSet` to the folder of one run, such as `sim_study/sim_moving`.
- **Related topics are plotted together.** `topic_groups.csv` lists the groups, such as Nav2 costmaps, localization and sensors. The script only draws the groups it finds in the data set. This was added after the refactor, to replace a single `all_rates.png` that was too crowded to read with 51 topics.
- **Rates are not corrected for simulator speed.** The old script could do this for Gazebo runs.
- **Topic names from text logs have no slashes.** `/imu/data_raw` is shown as `imu_data_raw`, because the log file names do not keep the slashes.

## Plots that were removed

Each refactor plan describes these under "Plots to add later", so they can be added back one at a time.

| Pipeline | Removed |
|---|---|
| CPU | All processes on one cumulative plot, share of the robot's total CPU, busier-or-quieter heatmap |
| Topic | Time between messages, messages received, share of message traffic, average rate of every topic, rate and regularity, and three plots comparing runs |

The topic pipeline's `summary.csv` file was also removed.

## Where the old files are

The old scripts, READMEs and `.mat` files are in `Old Files/`, unchanged, with one folder per pipeline. The old MATLAB scripts can still open their `.mat` files from there. To run an old Python script, give it the full path to the data, because `Data Files` did not move.

## How it was checked

All eight data sets with ROS2 data (two CPU logs and six topic data sets) were plotted with the new scripts.

- **CPU:** the number of processes and the total CPU time of the processes listed in the prompt matched the expected values for both logs. The bars of every process add up to its total CPU time in the 12-15-2026 log.
- **Topics:** the number of published and silent topics matched for all six data sets, and so did the highest rates listed in the prompt.
- **Topic groups:** every published topic in all six data sets is in a group. The group figures were only drawn with the final script for the 12-15-2026 data set.
- **Errors:** a log with no ROS2 processes, and a folder with no `hz_*.log` files, both stop with a clear message.
- **Old files:** compared with the last version before the refactor, and identical.

Not checked: the scripts were run on Linux with MATLAB R2026b only, not on Windows or in older versions. They were run from the command line, not with the Run button.
