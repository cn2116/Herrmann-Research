# Leo Rover experiment checklist

## Before the run

- [ ] Choose the topics to record. Fewer topics means less CPU used by the logger.
- [ ] Use the same topics and logging interval as the runs you'll compare with.
- [ ] Check that both loggers will run on the rover's Raspberry Pi, not on two different computers.
- [ ] Check that every node will be started with `ros2 launch` or `ros2 run`.
- [ ] Write down the conditions:
  - Date and run number
  - What the rover will do
  - Nodes running and settings changed
  - Battery level

## During the run

- [ ] Start the process logger:

  ```
  bash ./log_proc_usage_csv.sh
  ```

- [ ] Start the topic logger right after it, with your own topics in `include`:

  ```
  python3 topic_rate_logger.py --ros-args -p interval:=3.0 -p include:="['/cmd_vel', '/tf', '/imu/.*']"
  ```

- [ ] Leave the rover idle for 30–60 s.
- [ ] Start the nodes, then run the experiment for a few minutes.
- [ ] Write down the clock time of each event:
  - Nodes launched
  - Goal sent
  - Goal reached
  - Any restart or problem
- [ ] Stop both loggers with **Ctrl+C**.
- [ ] Repeat each condition at least 3 times, with new logs each time.

## After the run

- [ ] Copy `proc_by_cpu_*.csv` and its matching `proc_by_mem_*.csv` to `Process CPU Pipeline/Data Files/<date>/`.
- [ ] Copy `topic_rates_*.csv` to `Topic Frequency Pipeline/Data Files/<date>/`.
- [ ] Check that both `<date>` folders have exactly the same name, such as `12-15-2026`.
- [ ] Check that each folder holds only one recording. Name the next one `12-15-2026 run 2`.
- [ ] Set `csvFile` in `plotRos2Procs.m` and `dataSet` in `plotRos2Hz.m`, then run both.

## Check the plots the same day

- [ ] The process and topic plots have the same time range.
- [ ] The time range is about as long as the run.
- [ ] The processes and topics you expected are there.
- [ ] Events appear at the times you wrote down.

## Before drawing conclusions

- [ ] Zero CPU use may only mean the process wasn't in the top 40.
- [ ] A "silent" topic may have published before the logger subscribed, such as `/tf_static`.
- [ ] The topic logger uses CPU too, but isn't in the plots. It used about 0.9 of a core on 12-15-2026.
- [ ] Rates from a simulator depend on how fast it ran.
