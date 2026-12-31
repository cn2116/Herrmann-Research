# CPU use of ROS2 processes

This pipeline reads a robot log of running processes and plots how much CPU each ROS2 process used over time. One MATLAB script, `plotRos2Procs.m`, does everything.

You need MATLAB R2025a or newer. No toolboxes are needed.

## From log to plots

1. Copy the `proc_by_cpu_*.csv` file and its matching `proc_by_mem_*.csv` file into a date folder in `Data Files`, such as `12-15-2026`. If there is a topic log from the same recording, put it in a folder with the same name in the topic pipeline.
2. Open `plotRos2Procs.m` in MATLAB.
3. Set `csvFile` to the path of the `proc_by_cpu_*.csv` file, for example:

   ```matlab
   csvFile = fullfile('Data Files', '12-15-2026', 'proc_by_cpu_20261215_143210.csv');
   ```

4. Click **Run**. If MATLAB asks, choose **Change Folder**.
5. Open the plots in `Plots/<csv file name>/`.

A log with 25 processes makes 51 plots and takes about a minute and a half.

## The plots

| File | Shows | How to read it |
|---|---|---|
| `<process>_rate.png` | CPU rate of one process | Each bar covers 15 seconds. A height of 1 means one full core was busy, and 0.1 means a tenth of a core |
| `<process>_cumulative.png` | Total CPU time one process has used since the log started | The steeper the line, the harder the process is working. A flat line means it used almost no CPU |
| `all_rates.png` | The rate charts of all processes | All tiles have the same y-axis, so taller bars mean more CPU |

All plots have the same time range. 0 s is the first time in any process or topic log in the same date folder, so these plots line up with the topic plots. `sharedTimeRange.m`, in the folder above, finds this range.

To change the length of the bars, set `barSeconds` at the top of the script.

## How ROS2 processes are found

`ros2 launch` and `ros2 run` appear in the log as a process called `ros2`. The script starts from those and uses the `ppid` (parent process ID) column to find every process they started. It also looks for parents in the memory log, because a `ros2` process often uses too little CPU to be in the CPU log.

If several processes have the same name, their CPU times are added together.

## Limits of the data

- Keep only one recording in each date folder. For a second recording on the same day, use a new folder name in both pipelines, such as `12-15-2026 run 2`. Otherwise the time axis covers both recordings and the gap between them.
- Use the same date folder name in both pipelines. If the names do not match, the script gives no warning and uses only its own log's times, so the process and topic plots do not line up.
- Record the process and topic logs on the same computer. They are matched by clock time, so any difference between two computers' clocks becomes an error in the plots. For this reason, `proc_jetson` logs are not used to find the time range.
- CPU time is logged in whole seconds, so one second of CPU time in a 15-second bar has a height of 0.067. Small processes look blocky. Longer bars are smoother.
- Only the top 40 processes are logged. A process missing from a snapshot is drawn as using no CPU.
- A last block shorter than `barSeconds` is not drawn as a bar.
- Only nodes started with `ros2 launch` or `ros2 run` are found. A node started directly, such as `python3 my_node.py`, has a terminal as its parent and is left out. So is a node whose `ros2` process is in neither log.

## If something goes wrong

| Problem | Fix |
|---|---|
| MATLAB cannot find the `proc_by_cpu` file | Check `csvFile`, and check that MATLAB's current folder is this one |
| MATLAB cannot find the `proc_by_mem` file | Copy the memory log with the same date and time into the same folder |
| The time axis is much longer than the recording | The date folder holds more than one recording. Move the second one to its own folder in both pipelines |
| The process and topic plots do not line up | Check that both logs are in date folders with exactly the same name |
| `No ROS2 processes found` | Nothing in the log was started with `ros2`. This is expected for the Jetson log from 08-12-2026 |

Other plots that could be added are described at the end of [REFACTOR_PLAN_PROCESSES.md](../Refactor%20Files/REFACTOR_PLAN_PROCESSES.md).
