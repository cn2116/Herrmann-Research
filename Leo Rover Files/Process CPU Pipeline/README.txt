LEO ROVER ROS2 PROCESS PLOTS - FROM CSV TO PLOTS
================================================

This folder turns the rover's ps logs (proc_by_cpu_*.csv) into CPU plots for
every ROS2 node. There are two steps: a Python prep step that reads the CSVs
into a .mat file, and a MATLAB plot step that draws the figures. No code
edits are needed for a new log; you only change settings at the top of the
MATLAB script.

Folder layout (everything except the plots stays inside "Leo Rover
Files\Process CPU Pipeline"; its sibling folder "Leo Rover
Files\Topic Frequency Pipeline" holds the separate ros2 topic hz pipeline,
with its own README.txt):

    Data Files\           the CSV logs (inputs, never changed)
    read_proc_csv.py      prep step (Python)
    plotRos2Procs.m       plot step (MATLAB)
    Workspace\<exp>.mat   written by the prep step

The plot step writes its PNGs outside this folder, to

    C:\Users\nidro\Desktop\CUA Folders\CUA--Fifth Semester, Junior\Research\Leo Rover Plots\CPU Process Plots\

    <exp>\                one folder per experiment:
      <node>\               <node>_stair.png, <node>_rate.png
                            (one folder per ROS2 node)
      session_<label>\      session_<label>_stair.png, _rate.png,
                            _capacity.png, _ratio.png
                            (one folder per run)

<exp> is the date-time stamp of the first run that has ROS2 processes, for
example 20260812_133251, so each experiment gets its own .mat and folder.


1. WHAT YOU NEED
================

1. Python 3. Check it from a terminal (PowerShell or Command Prompt):

       python --version

2. The two Python packages the prep step uses:

       pip install numpy scipy

3. MATLAB (R2026b tested). No toolboxes are needed.


2. COPY THE DATA
================

1. Copy the rover's proc_by_cpu_*.csv files into "Data Files\". The
   proc_by_mem_*.csv files are optional (see --merge-mem below). Jetson logs
   (proc_jetson_cpu_*.csv) may go in too; they are read but usually hold no
   ROS2 processes.

2. To keep experiments apart, you can instead make a new subfolder per
   experiment, for example "Data Files\drive_test_1\", and copy that
   experiment's CSVs into it. A folder is read on its own: subfolders are
   not searched.

Each CSV file is one "run" (one logging session). The logger takes a ps
snapshot about every 3 s (a "collection") and keeps the top 40 processes.


3. PREP STEP (PYTHON)
=====================

1. Open a terminal in "Leo Rover Files\Process CPU Pipeline". In File
   Explorer you can click the address bar, type powershell and press Enter.
   (If on Linux, open a terminal there.) Or cd to it from any terminal:

       cd "C:\Users\nidro\Desktop\Herrmann-Research\Leo Rover Files\Process CPU Pipeline"

2. Run:

       python read_proc_csv.py "Data Files\08-12-2026" (the folder where the .csv files are)

   or, for an experiment subfolder:

       python read_proc_csv.py "Data Files\drive_test_1"

3. Check the summary. For the 12 Aug 2026 log it prints:

       skip proc_jetson_cpu_20260812_133237.csv: no ROS2 processes in 40
         collections (if ROS2 runs elsewhere on this device, use --include
         REGEX)
       run 1: pi_20260812_133251  41 collections, 574 ROS2 rows, 1045 other
         rows

       13 nodes (PIDs; sightings = collections listing the node):
         component_container         PIDs 828         sightings 41/41
         firmware_message_converter  PIDs 824         sightings 41/41
         firmware_parameter_bridge   PIDs 827         sightings 41/41
         heading_controller          PIDs 830         sightings 41/41
         imu_filter                  PIDs 825         sightings 41/41
         leo_system                  PIDs 829         sightings 41/41
         micro_ros_agent             PIDs 756         sightings 41/41
         odom_filter                 PIDs 826         sightings 41/41
         robot_state_publisher       PIDs 820         sightings 41/41
         ros2                        PIDs 650,651     sightings 41/41
         rosapi_node                 PIDs 823         sightings 41/41
         rosbridge_websocket         PIDs 822         sightings 41/41
         web_video_server            PIDs 821         sightings 41/41

       saved ...\Leo Rover Files\Process CPU Pipeline\Workspace\20260812_133251.mat

   (The two long lines are wrapped here; on screen each is one line.)
   "41/41" means the node was listed in all 41 snapshots. The list of node
   names is what you choose from for nodeFilter in the plot step.

4. A .mat file now sits in "Workspace\". Its name is printed on the last
   line.

Options (add them after the folder name):

    -o Workspace\my_name.mat   save under another name
    --merge-mem                also take sightings from the matching
                               proc_by_mem_*.csv (same timestamps); rows
                               already in the cpu file are not doubled
    --all-procs                keep every process, not only ROS2 (the
                               logger's own "ps" row is always dropped)
    --include REGEX            keep only rows whose command line (args) or
                               name (comm) matches REGEX, instead of the
                               ROS2 rule
    --exclude REGEX            drop rows matching REGEX

The ROS2 rule keeps a row when its command line contains /opt/ros/,
install/ or ros2_ws, or its name starts with micro_ros. The node name is
taken from the command line (the program after /lib/<package>/), because
ps cuts names to 15 characters and every Python node shows as "python3".
Everything else (except the ps row) is kept separately as "other" for the
capacity plot.

Example: keep only nodes from your own workspace and drop rosapi:

    python read_proc_csv.py "Data Files\08-12-2026" --include "ros2_ws" --exclude "rosapi"


4. PLOT STEP (MATLAB)
=====================

1. Start MATLAB and change to this folder, for example:

       cd 'C:\Users\nidro\Desktop\Herrmann-Research\Leo Rover Files\Process CPU Pipeline'

2. Open plotRos2Procs.m. Under SETTINGS, set matFile to the file the prep
   step saved:

       matFile = fullfile('Workspace', '20260812_133251.mat');

   If the hardware changed, also set the core counts (all cores = 100% on
   the capacity plot). The Pi has 4 cores. The Jetson value of 6 assumes an
   Orin Nano; check your model:

       nCores = struct('pi', 4, 'jetson', 6);

3. Run it from the MATLAB command window:

       plotRos2Procs

4. The PNGs appear in an <exp> folder, for example "20260812_133251\",
   inside the plots folder set by plotsDir:

       C:\Users\nidro\Desktop\CUA Folders\CUA--Fifth Semester, Junior\Research\Leo Rover Plots\CPU Process Plots

   They are sorted into one folder per node and one per session (run):

       20260812_133251\micro_ros_agent\micro_ros_agent_rate.png
       20260812_133251\session_pi_20260812_133251\
           session_pi_20260812_133251_capacity.png

   With all six plots on and 13 nodes, that is 13 node folders with 2
   PNGs each (<node>_stair.png and <node>_rate.png) and one session folder
   per run with 4 PNGs. Re-running overwrites them. The console also prints the
   %CPU refinement check (see TROUBLESHOOTING) and a table of each node's
   TIME total and share of the rover.

To plot a single node, set nodeFilter (any part of the name works, upper or
lower case; the prep step printed the names to choose from):

    nodeFilter = {'micro_ros_agent'};
    nodeFilter = {'heading'};                 % finds heading_controller
    nodeFilter = {'micro_ros', 'rosbridge'};  % several nodes

Then only those nodes get <node>_stair.png and <node>_rate.png, and the
session PNGs show only them and get a suffix: _<node> for one node (for
example session_pi_20260812_133251_rate_heading_controller.png) or
_selected for several (they go in the same session folder, next to the
all-node versions). The capacity plot still shows the whole rover, with
the other ROS2 nodes merged into one gray "rest of ROS2" layer. Set
nodeFilter = {} to go back to all nodes.

To choose which plots to make, edit the plotsToMake list at the very top of
the script: delete a line or put % in front of it. {'all'} makes all six.
The six keys are:

    nodeStair      <node>_stair.png              one figure per node
    nodeRate       <node>_rate.png               one figure per node
    sessionStair   session_<label>_stair.png     one figure per run
    sessionRate    session_<label>_rate.png      one figure per run
    capacity       session_<label>_capacity.png  one figure per run
    ratio          session_<label>_ratio.png     one figure per run

For example, plotsToMake = {'nodeRate', 'capacity'}; together with
nodeFilter = {'heading'}; makes only heading_controller_rate.png and
session_pi_20260812_133251_capacity_heading_controller.png. See READING THE
PLOTS for what each one shows.

Other settings: plotsDir (the folder all plots are saved under; change it if
you move the plots or use another computer), outDir ('' = <plotsDir>\<exp>;
the node and session folders are made inside it), saveFigures (false = draw
the figures but write no PNGs), smoothWin_s (moving-average window, 15 s).


5. READING THE PLOTS
====================

Words used below:
  run         one CSV file, one logging session
  snapshot    one ps listing (one "collection"), about every 3 s
  TIME        ps's cumulative CPU time of a process, in WHOLE seconds
  %CPU        ps's %CPU, which is the LIFETIME average:
              CPU time / process age x 100, cut (truncated, not
              rounded) to 0.1
  CPU rate    CPU seconds used per elapsed second. 1.0 = one full core;
              the Pi has 4 cores, so the whole Pi is 4.0.
  <label>     the run label, e.g. pi_20260812_133251

nodeStair  (<node>_stair.png, one figure per node)
--------------------------------------------------
- Shows the cumulative CPU time the node has used since it was first seen
  in the log, against elapsed time since the log started.
- One line per run. Dots mark each snapshot that listed the node; the line
  is held flat in between and ends at the last sighting.
- The slope is how hard the node is working: steeper = more CPU.
- Steps are 1 s tall because the log records TIME in whole seconds.
- "Since first sighting" means CPU the node used before logging started is
  left out. If a node has several processes (PIDs), they are summed.

nodeRate  (<node>_rate.png, one figure per node, a tile per run)
----------------------------------------------------------------
- Shows the CPU rate (CPU s per elapsed s; 1.0 = one full core) between
  consecutive snapshots.
- Bars come from the whole-second TIME column: bar height = increase in
  TIME / time between snapshots, so bar area = CPU used. Full blue = all of
  the node's PIDs were seen at both ends of the interval; light blue = only
  some were; gray = not observed, which is NOT the same as zero. Because
  TIME only moves in whole seconds, a steady 0.09 load shows as mostly
  empty intervals with an occasional 0.33 bar (1 s in 3 s).
- The thin orange line is a sharper rate refined from %CPU. Since
  %CPU = 100 x CPU time / age, CPU time = %CPU x age / 100. The age is not
  logged, so it is fitted: every snapshot's %CPU and TIME limit the age to
  a range, and the script takes the middle of the overlap of all those
  ranges. With the age known, each snapshot's %CPU gives CPU time to about
  0.1 s instead of 1 s. That value is also kept inside TIME's whole second,
  and forced never to decrease from one snapshot to the next (CPU time
  cannot go down), so the refined rate is never negative. The shaded band
  is the uncertainty from %CPU's 0.1 step, the fitted age, and the log's
  whole-second timestamps.
- ps cuts %CPU down to 0.1 (procps uses integer maths), so 7.4 means
  7.4-7.5. pcpuQuant = 'floor' in the settings assumes this; 'round' is
  only for a ps that rounds instead.
- The thick orange line is a moving average of the thin line over
  smoothWin_s (15 s). Its band is narrower, because the rounding error is
  spread over the whole window. The thin line itself is noisy: over one
  3 s interval the rounding error is about as big as the signal for small
  nodes, so read the thick line.
- The dashed line is the lifetime-average rate from ps %CPU / 100. Thick
  line above dashed = the node is busier now than its average since
  launch; below = quieter.

sessionStair  (session_<label>_stair.png, one figure per run)
-------------------------------------------------------------
- The same quantity as nodeStair, but with every selected node on one set
  of axes (legend on the right), so you can see which nodes dominate CPU in
  that session.

sessionRate  (session_<label>_rate.png, one figure per run)
-----------------------------------------------------------
- The same layers as nodeRate, one tile per node, sorted by total CPU
  (TIME seconds in brackets in each tile title). All tiles share one
  y-axis, so they can be compared directly.

capacity  (session_<label>_capacity.png, one figure per run)
------------------------------------------------------------
- Shows each node's share of the rover's total CPU, where all nCores cores
  = 100% (so one full core on the Pi = 25%).
- Left panel: stacked areas over time, one colour per node, using the
  smoothed refined rate (the thick line of nodeRate) x 100 / nCores. The
  black line (white in MATLAB's dark theme) is the ROS2 total; it has gaps
  where any node was not observed.
- On top of the stack is a light gray "other, visible (top-40)" layer: the
  non-ROS processes that made the top 40. It is a lower bound, because
  smaller processes are not logged.
- Right panel: each node's average share for the session,
  (TIME increase / run length) / nCores x 100, with a "ROS2 total" bar at
  the top. Error bars are +/-1 s of TIME per PID (TIME's whole-second
  resolution); the diamond is the same mean from the refined values, which
  should sit inside the error bar.
- With nodeFilter set, the other ROS2 nodes are merged into one gray "rest
  of ROS2" layer underneath and the selected node(s) are drawn in colour on
  top, so you see the node's share against the whole rover.
- 12 Aug 2026: ROS2 total 9.1% (0.36 of one core); micro_ros_agent and
  rosbridge_websocket 2.3% each; heading_controller 1.0%.

ratio  (session_<label>_ratio.png, one figure per run)
------------------------------------------------------
- A heatmap: nodes are rows (sorted by total CPU), time runs left to right.
  Colour = current rate (the smoothed refined rate) / lifetime average
  (%CPU), on a log scale from 1/4x to 4x. The ends are open: anything
  above 4x shows as 4x, and anything below 1/4x, including a current rate
  of zero, shows as 1/4x.
- White = working at its usual level; red = busier than its average since
  launch; blue = quieter; gray = not observed, or a 0.0% lifetime average
  (ratio undefined).
- Each cell spans exactly the time between two snapshots, so a longer gap
  in the log shows as a wider cell.
- Example: a node at 2x is using twice its long-run share right now. On
  12 Aug 2026 micro_ros_agent and rosbridge_websocket sit at about 1.2x
  for most of the log, matching their %CPU rising from 7.4 to 8.3 and 7.2
  to 8.0.
- For very small nodes (under about 1% of a core) a single 0.1 step in
  %CPU is enough to swing the ratio to 1/4x or 4x for one window. Check the
  band in the rate plot before reading much into isolated dark cells on
  those rows.


6. TROUBLESHOOTING
==================

"is missing column(s): ..."
    The CSV header must contain timestamp, pid, pcpu, time, comm and args.
    The logger format changed, or the file is not a proc_by_cpu log. Open
    it in Notepad and check the first line.

"skip ...: no ROS2 processes" or "no run had ROS2 processes"
    Normal for the Jetson logs, which have no ROS processes. If ROS2 does
    run there under another path, tell the prep step what to look for, for
    example:

        python read_proc_csv.py "Data Files\08-12-2026" --include "my_ros_ws|ros2"

"refinement (%CPU floor): N of M sightings tightened by TIME or monotonicity"
    At N snapshots the range %CPU allows for the CPU time was narrowed,
    either by TIME's whole second or because CPU time cannot go down
    between snapshots. This is normal and only makes the estimate sharper.
    On 12 Aug 2026: 279 of 574, 1 of 14 ROS PIDs TIME-based.

"... TIME-based (<reason>)"
    For that PID the refinement is not usable, so its TIME values are used
    (as TIME + 0.5 +/- 0.5 s). Reasons:
      %CPU = 0                  the process shows 0.0 %CPU
      age unbounded             %CPU never pins down how old it is
      refined error >= 0.5 s    no sharper than TIME (old or idle process)
      no consistent age /       the snapshots contradict each other: the
      no nondecreasing fit      age fit is wrong, e.g. a process restarted
                                under the same PID, or pcpuQuant is wrong
    The first three are normal for many "other" PIDs. The last two on a
    busy ROS node are worth a look.

'python' is not recognized / 'pip' is not recognized
    Python is not on the PATH. Try "py" instead of "python" (and
    "py -m pip install numpy scipy"), or reinstall Python from python.org
    with "Add python.exe to PATH" ticked.

"read_proc_csv: needs numpy and scipy"
    Run:  pip install numpy scipy

MATLAB: "Unable to find file or directory ... .mat"
    matFile does not match the name the prep step printed, or MATLAB is in
    another folder. cd to "Leo Rover Files\Process CPU Pipeline" first.

MATLAB: "nodeFilter '...' matches no node"
    The error lists the available node names; use part of one of them.

MATLAB: "Unknown plot name(s)" / "nothing to plot"
    plotsToMake has a typo or is empty. The error lists the six valid
    names.


7. LOGGER TIPS
==============

The refinement exists because the logger records TIME in whole seconds and
%CPU to 0.1. Adding any of these ps / proc fields to the logger would make
the numbers sharper:

- etimes (exact process age in seconds): removes the age fit entirely, so
  CPU time = %CPU x etimes / 100 directly.
- nproc (the core count), logged once: removes the need to set nCores.
- utime + stime from /proc/<pid>/stat: CPU time in 10 ms ticks instead of
  whole seconds, which makes the refinement unnecessary.
