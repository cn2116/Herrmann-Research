# Herrmann Research

Data and analysis tools for research on robot **metareasoning**: adjusting how a robot reasons while it runs in order to improve its performance, for example by lowering its CPU use.

The current work is on a Leo Rover running ROS 2 (Jazzy). The repo holds logs from the rover and from Gazebo simulations, plus two pipelines that turn those logs into plots:

| Pipeline | Question it answers | Input |
|---|---|---|
| [Process CPU](Leo%20Rover%20Files/Process%20CPU%20Pipeline) | How much CPU does each ROS 2 node use, and when? | `ps` snapshots (`proc_by_cpu_*.csv` and `proc_by_mem_*.csv`) |
| [Topic Frequency](Leo%20Rover%20Files/Topic%20Frequency%20Pipeline) | How often is each ROS 2 topic published, and when? | Topic rate logs (`topic_rates_*.csv`) or `ros2 topic hz` logs (`hz_*.log`) |

Both work the same way: one MATLAB script reads the raw logs and saves the plots.

```
raw logs (Data Files/)  →  plotRos2*.m  →  PNG plots (Plots/)
```

The process and topic plots of one recording share the same time axis, so they can be compared directly.

## Repository layout

```
Leo Rover Files/
├── Process CPU Pipeline/
│   ├── Data Files/          ps logs, one folder per date
│   ├── plotRos2Procs.m      logs → plots
│   └── README.md            instructions
├── Topic Frequency Pipeline/
│   ├── Data Files/          topic logs, one folder per date (.csv) or per run (.log)
│   ├── plotRos2Hz.m         logs → plots
│   ├── topic_groups.csv     which topics are plotted together
│   └── README.md            instructions
├── EXPERIMENT_CHECKLIST.md  what to do before, during and after a run on the rover
├── sharedTimeRange.m        finds the time range shared by the process and topic plots
├── Old Files/               the previous, more complex version of both pipelines
└── Refactor Files/
    ├── REFACTOR_PLAN_PROCESSES.md   the prompt used to simplify the CPU pipeline, with plots to add later
    ├── REFACTOR_PLAN_TOPICS.md      the same for the topic pipeline
    └── REFACTOR_CHANGES.md          what changed between the old and new versions
Write Up/
└── Write Up.docx            working draft of the research write-up
```

## Requirements

MATLAB R2025a or newer (tested on R2026b). No toolboxes are needed.

## Quick start

To record new data on the rover, follow the [experiment checklist](Leo%20Rover%20Files/EXPERIMENT_CHECKLIST.md).

Before plotting, put the logs in the right folders so that the process and topic plots line up:

- **Use the same date folder name in both pipelines**, such as `12-15-2026`. If the names do not match, there is no warning, and each script uses only its own log's times.
- **Keep only one recording in each date folder.** For a second recording on the same day, use a new name in both pipelines, such as `12-15-2026 run 2`. Otherwise the time axis covers both recordings and the gap between them.
- **Record both logs on the same computer.** Any difference between two computers' clocks becomes an error in the plots.

### CPU use per process

1. Open `Leo Rover Files/Process CPU Pipeline/plotRos2Procs.m` in MATLAB.
2. Set `csvFile` to a `proc_by_cpu_*.csv` log. The matching `proc_by_mem_*.csv` must be in the same folder.
3. Click **Run**. If MATLAB asks, choose **Change Folder**.
4. Open the plots in `Plots/<csv file name>/`.

### Publishing rate per topic

1. Open `Leo Rover Files/Topic Frequency Pipeline/plotRos2Hz.m` in MATLAB.
2. Set `dataSet` to a `topic_rates_*.csv` file, or to a folder of `hz_*.log` files.
3. Click **Run**. If MATLAB asks, choose **Change Folder**.
4. Open the plots in `Plots/<data set name>/`.

The `Plots` folders are not saved to the repo.

## Data

| Data | Source | Contents |
|---|---|---|
| CPU, `08-12-2026` | Rover's Raspberry Pi and Jetson | 13 ROS 2 processes on the Pi; none in the Jetson log |
| CPU, `12-15-2026` | Rover's Raspberry Pi | 25 ROS 2 processes, including the Nav2 navigation stack |
| Topics, `sim_study` | Gazebo | 2 runs (stationary and moving), 12 topics |
| Topics, `nav2_sim` | Gazebo with Nav2 | 3 runs, up to 91 topics |
| Topics, `12-15-2026` | Rover | 108 topics in one CSV, same session as the CPU log of that date |

## Reading the results

- **CPU logs hold only the top 40 processes** in each snapshot, taken about every 3 seconds. A node missing from a snapshot was not observed, but the plots draw it as using no CPU.
- **Simulated topic rates depend on simulator speed.** Gazebo often runs slower than real time, which lowers every simulated sensor's rate. The plots do not correct for this.
- **The process and topic plots line up by clock time.** 0 s is the first time in any process or topic log in the date folder. `proc_jetson` logs are not used, because they come from a different computer.
- **Topics in the `hz` logs were measured one after another**, so their time axes do not line up with each other. They contain no clock times, so they cannot be lined up with the process plots either.

Each pipeline's `README.md` explains the steps, the plots and the limits of the data: [Process CPU](Leo%20Rover%20Files/Process%20CPU%20Pipeline/README.md), [Topic Frequency](Leo%20Rover%20Files/Topic%20Frequency%20Pipeline/README.md).

## Things to do

- **Comparing CPU use with topic rates.** The time axes now line up, but no plot shows both together yet. Section 8 of the [old Topic Frequency README](Leo%20Rover%20Files/Old%20Files/Topic%20Frequency%20Pipeline/README.md) describes the planned plots.
- **Logging events automatically.** A small `event_logger.py`, run on the rover next to the other two loggers, would save the clock time of each event to an `events_*.csv` file: when a Nav2 goal starts, succeeds, is canceled or is aborted (from `/navigate_to_pose/_action/status`), when nodes appear or disappear, and short notes typed during the run. The MATLAB scripts could then mark each event with a labeled line on the process and topic plots. Until then, write the times down by hand.
- **Adding back other plots**, such as the share of total CPU or comparisons between runs. They are listed in the refactor plans for [CPU](Leo%20Rover%20Files/Refactor%20Files/REFACTOR_PLAN_PROCESSES.md) and [topics](Leo%20Rover%20Files/Refactor%20Files/REFACTOR_PLAN_TOPICS.md).
