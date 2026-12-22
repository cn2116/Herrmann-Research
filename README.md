# Herrmann Research

Data and analysis tools for research on robot **metareasoning**: adjusting how a robot reasons while it runs in order to improve its performance, for example by lowering its CPU use.

The current work is on a Leo Rover running ROS 2 (Jazzy). The repo holds logs from the rover and from Gazebo simulations, plus two pipelines that turn those logs into plots:

| Pipeline | Question it answers | Input |
|---|---|---|
| [Process CPU](Leo%20Rover%20Files/Process%20CPU%20Pipeline) | How much CPU does each ROS 2 node use, and when? | `ps` snapshots (`proc_by_cpu_*.csv`) |
| [Topic Frequency](Leo%20Rover%20Files/Topic%20Frequency%20Pipeline) | How often is each ROS 2 topic published, and how steadily? | `ros2 topic hz` logs (`hz_*.log`) |

Both work the same way: a Python script reads the raw logs into a `.mat` file, and a MATLAB script draws the plots from it.

```
raw logs (Data Files/)  →  read_*.py  →  Workspace/<experiment>.mat  →  plotRos2*.m  →  PNG plots
```

## Repository layout

```
Leo Rover Files/
├── Process CPU Pipeline/
│   ├── Data Files/          ps logs, one folder per date
│   ├── Workspace/           .mat files made by the Python script
│   ├── read_proc_csv.py     step 1: CSV → .mat
│   ├── plotRos2Procs.m      step 2: .mat → plots
│   ├── README.txt           full instructions
│   └── REFACTOR_PLAN.md     plan for simplifying plotRos2Procs.m (not carried out yet)
└── Topic Frequency Pipeline/
    ├── Data Files/          hz logs, one folder per experiment, one subfolder per run
    ├── Workspace/           .mat files made by the Python script
    ├── read_hz_logs.py      step 1: logs → .mat
    ├── plotRos2Hz.m         step 2: .mat → plots and summary.csv
    └── README.txt           full instructions
Write Up/
└── Write Up.docx            working draft of the research write-up
```

## Requirements

- Python 3 with NumPy and SciPy: `pip install numpy scipy`
- MATLAB (tested on R2026b; no toolboxes needed)

## Quick start

The `.mat` files for the 12 August CPU log and both simulation experiments are already in the repo, so you can skip step 1 for those.

**Before plotting:** set `plotsDir` under `SETTINGS` in each MATLAB script. It is an absolute path to one person's computer, and plots are saved there, outside this repo.

### CPU use per node

1. In a terminal, from the repo root:

   ```powershell
   cd "Leo Rover Files\Process CPU Pipeline"
   python read_proc_csv.py "Data Files\08-12-2026"
   ```

   Point the script at a dated folder, not at `Data Files` itself, because it does not search subfolders.

2. In MATLAB, open `plotRos2Procs.m`, set `matFile` to the file step 1 saved (`Workspace\20260812_133251.mat` here), and run `plotRos2Procs`.

### Publishing rate per topic

1. In a terminal, from the repo root:

   ```powershell
   cd "Leo Rover Files\Topic Frequency Pipeline"
   python read_hz_logs.py "Data Files\sim_study"
   ```

   Point the script at an experiment folder. Each subfolder inside it counts as one run.

2. In MATLAB, open `plotRos2Hz.m`, set `matFile` (`Workspace\sim_study.mat` here), and run `plotRos2Hz`.

To choose which plots are made, edit `plotsToMake` at the top of either MATLAB script. `nodeFilter` and `topicFilter` limit the plots to certain nodes or topics.

## Data

| Data | Source | Contents | `.mat` in repo |
|---|---|---|---|
| CPU, `08-12-2026` | Rover's Raspberry Pi and Jetson | 13 ROS 2 nodes on the Pi; none in the Jetson log | Yes |
| CPU, `12-15-2026` | Rover's Raspberry Pi | 26 node names, including the Nav2 navigation stack | No, run step 1 |
| Topics, `sim_study` | Gazebo | 2 runs (stationary and moving), 12 topics | Yes |
| Topics, `nav2_sim` | Gazebo with Nav2 | 3 runs, 91 topics | Yes |
| Topics, `12-15-2026` | Rover | 108 topics in one CSV, same session as the CPU log of that date | No, see below |

## Reading the results

- **CPU logs hold only the top 40 processes** in each snapshot, taken about every 3 seconds. A node missing from a snapshot was not observed, which is not the same as using no CPU.
- **Simulated topic rates depend on simulator speed.** Gazebo often runs slower than real time, which lowers every simulated sensor's rate. `plotRos2Hz.m` also reports rates corrected for this.
- **Topics in the `hz` logs were measured one after another**, so their time axes do not line up with each other.

Each pipeline's `README.txt` explains every plot, setting and option, and covers troubleshooting: [Process CPU](Leo%20Rover%20Files/Process%20CPU%20Pipeline/README.txt), [Topic Frequency](Leo%20Rover%20Files/Topic%20Frequency%20Pipeline/README.txt).

## Not done yet

- **Reading the 12-15-2026 topic data.** `topic_rates_*.csv` is a different format from the `hz_*.log` files, and `read_hz_logs.py` cannot read it.
- **Comparing CPU use with topic rates.** Section 8 of the Topic Frequency `README.txt` describes the planned plots.
- **Simplifying `plotRos2Procs.m`**, following `REFACTOR_PLAN.md`.
