% plotRos2Procs.m - plots the CPU use of every ROS2 process in one robot log.
%
% Set csvFile below and click Run. See README.md for the steps.

%% Settings
csvFile     = fullfile('Data Files', '12-15-2026', 'proc_by_cpu_20261215_143210.csv');
plotsFolder = 'Plots';
barSeconds  = 15;    % length of time covered by each bar

%% 1. Read the log
% Each row is one process in one snapshot. Snapshots are about 3 s apart.
cpuLog = readtable(csvFile, 'TextType', 'string', 'Delimiter', ',');
snapshots = unique(cpuLog.timestamp);
addpath('..')    % sharedTimeRange.m is in the folder above
[startTime, endTime] = sharedTimeRange(csvFile);
time = seconds(snapshots - startTime);              % seconds since the recording started
timeRange = [0, seconds(endTime - startTime)];      % same time range on every plot

%% 2. Find the ROS2 processes from their parents
% pid is a process's own number. ppid is the number of its parent, the process
% that started it. "ros2 launch" and "ros2 run" are logged as a process called
% ros2, which is the parent of every node it starts.
%
% A ros2 process uses so little CPU that it can be missing from the CPU log, so
% the matching memory log is also used to find parents.
memoryLog = readtable(strrep(csvFile, '_cpu_', '_mem_'), 'TextType', 'string', 'Delimiter', ',');
columns = ["pid", "ppid", "comm"];
family = unique([cpuLog(:, columns); memoryLog(:, columns)]);

% The numbers alone cannot show which parent is ROS2, so start from the name.
rosPids = unique(family.pid(family.comm == "ros2"));
if isempty(rosPids)
    error('No ROS2 processes found in %s', csvFile)
end

% Add the children of the processes found so far, then their children, and so
% on. Stop when a pass finds nothing new.
count = 0;
while numel(rosPids) > count
    count = numel(rosPids);
    children = family.pid(ismember(family.ppid, rosPids));
    rosPids = union(rosPids, children);
end
cpuLog = cpuLog(ismember(cpuLog.pid, rosPids), :);

% A "<defunct>" process has finished and has lost its command line, so it
% cannot be named. Its CPU time no longer changes, so its rows can be removed.
cpuLog = cpuLog(~contains(cpuLog.args, "<defunct>"), :);

% Name each process for the plots: the text after the last "/" in its command
% line, up to the next space. In the pattern, .*/ is everything up to the last
% "/", and ([^/\s]+) is the name. '$1' keeps only the part in parentheses.
cpuLog.name = regexprep(cpuLog.args, '^.*/([^/\s]+).*$', '$1');
names = unique(cpuLog.name);

%% 3. Find the cumulative CPU time
% One row per snapshot, one column per process name. One name can have several
% pids, because a program can be restarted or run more than once. Loop over the
% pids and add each one to the column for its name.
cpuTime = zeros(numel(snapshots), numel(names));
for pid = unique(cpuLog.pid)'
    rows = cpuLog(cpuLog.pid == pid, :);
    [~, when] = ismember(rows.timestamp, snapshots);    % snapshot number of each row
    used = zeros(numel(snapshots), 1);
    used(when) = rows.time - rows.time(1);              % CPU time since first seen
    % CPU time never goes down, so the largest value so far (cummax) fills in
    % the snapshots where the process is missing.
    used = cummax(used);
    column = names == rows.name(1);
    cpuTime(:, column) = cpuTime(:, column) + used;
end

%% 4. Find the CPU rate
% Split the log into equal blocks of time. The rate in a block is the CPU time
% used in it, divided by its length. interp1 estimates the CPU time at the edges
% of the blocks, which fall between snapshots.
edges = (time(1) : barSeconds : time(end))';
rate = diff(interp1(time, cpuTime, edges)) / barSeconds;
barTime = edges(1:end-1) + barSeconds / 2;    % middle of each block

%% 5. Draw and save the plots
[~, logName] = fileparts(csvFile);
outputFolder = fullfile(plotsFolder, logName);
if ~isfolder(outputFolder), mkdir(outputFolder); end

% Two plots per process. Reusing one hidden figure is faster than making new ones.
fig = figure('Visible', 'off');
theme(fig, 'light')
for i = 1:numel(names)
    bar(barTime, rate(:, i), 1)
    title(names(i), 'Interpreter', 'none')    % 'none' prints underscores as they are
    xlabel('Time since recording start (s)')
    ylabel('CPU rate (1 = one full core)')
    xlim(timeRange)
    grid on
    saveas(fig, fullfile(outputFolder, names(i) + "_rate.png"))

    plot(time, cpuTime(:, i), 'LineWidth', 1.5)
    title(names(i), 'Interpreter', 'none')
    xlabel('Time since recording start (s)')
    ylabel('CPU time used (s)')
    xlim(timeRange)
    grid on
    saveas(fig, fullfile(outputFolder, names(i) + "_cumulative.png"))
end
close(fig)

% One figure with the rate of every process, all with the same y-axis range.
fig = figure('Visible', 'off', 'Position', [0 0 1600 1000]);
theme(fig, 'light')
tiles = tiledlayout(fig, 'flow', 'TileSpacing', 'compact');
for i = 1:numel(names)
    nexttile
    bar(barTime, rate(:, i), 1)
    title(names(i), 'Interpreter', 'none')
    ylim([0, 1.05 * max(rate, [], 'all')])
    xlim(timeRange)
    grid on
end
title(tiles, "CPU rate of every process: " + logName, 'Interpreter', 'none')
xlabel(tiles, 'Time since recording start (s)')
ylabel(tiles, 'CPU rate (1 = one full core)')
saveas(fig, fullfile(outputFolder, 'all_rates.png'))
close(fig)

fprintf('%d processes. Saved %d plots in %s\n', numel(names), 2 * numel(names) + 1, outputFolder)
