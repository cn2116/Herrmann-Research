% plotRos2Hz.m - plots the publishing rate of every ROS2 topic in one data set.
%
% Set dataSet below and click Run. See README.md for the steps.

%% Settings
% A .csv file, or a folder of hz_*.log files
dataSet     = fullfile('Data Files', '12-15-2026', 'topic_rates_20261215_143242.csv');
plotsFolder = 'Plots';

%% 1. Read the data
% Both functions are at the end of this file. They return the same kind of
% table, with the columns topic, time (s) and rate (Hz), so the rest of the
% script does not need to know which format was used.
if endsWith(dataSet, '.csv')
    addpath('..')    % sharedTimeRange.m is in the folder above
    [startTime, endTime] = sharedTimeRange(dataSet);
    data = readCsv(dataSet, startTime);
    timeRange = [0, seconds(endTime - startTime)];    % same time range on every plot
else
    data = readHzLogs(dataSet);
    timeRange = [0, max(data.time)];    % these logs have no clock times to match
end

%% 2. Separate the silent topics
% A topic that never published has nothing to plot, so only print its name.
topics = unique(data.topic(data.rate > 0));
silent = setdiff(unique(data.topic), topics);
fprintf('%d topics published. %d were silent:\n', numel(topics), numel(silent))
fprintf('  %s\n', silent)

%% 3. Draw and save the plots
[~, dataName] = fileparts(dataSet);
outputFolder = fullfile(plotsFolder, dataName);
if ~isfolder(outputFolder), mkdir(outputFolder); end

% One plot per topic. Reusing one hidden figure is faster than making new ones.
fig = figure('Visible', 'off');
theme(fig, 'light')
for i = 1:numel(topics)
    rows = data(data.topic == topics(i), :);
    bar(rows.time, rows.rate, 1)
    title(topics(i), 'Interpreter', 'none')    % 'none' prints underscores as they are
    xlabel('Time (s)')
    ylabel('Rate (Hz)')
    xlim(timeRange)
    ylim([0, 1.1 * max(rows.rate)])    % leave a little space above the tallest bar
    grid on
    % File names cannot contain "/", so /imu/data becomes imu_data.
    fileName = strrep(strip(topics(i), 'left', '/'), '/', '_');
    saveas(fig, fullfile(outputFolder, fileName + "_rate.png"))
end
close(fig)

% Read the general list of topic groups. Each row has a group name and a pattern
% that describes the topic names in that group.
groups = readtable('topic_groups.csv', 'TextType', 'string', 'Delimiter', ',', 'ReadVariableNames', true);

% Compare the topics found in this data set with each row of the list. A topic
% goes in the first group it matches. The patterns use names like imu_data, so
% write /imu/data that way first.
shortNames = replace(strip(topics, 'left', '/'), '/', '_');
group = strings(size(topics));    % "" means the topic is not in a group yet
for g = 1:height(groups)
    match = contains(shortNames, regexpPattern(groups.pattern(g)));
    group(match & group == "") = groups.name(g);
end

% Draw one figure per group, in the same order as the list. Save them in their
% own folder, apart from the single-topic plots.
groupFolder = fullfile(outputFolder, 'Topic Groups');
if ~isfolder(groupFolder), mkdir(groupFolder); end
for name = unique(groups.name, 'stable')'
    members = topics(group == name);
    if isempty(members), continue, end    % this data set has no topics in the group

    fig = figure('Visible', 'off', 'Position', [0 0 1600 1000]);
    theme(fig, 'light')
    tiles = tiledlayout(fig, 'flow', 'TileSpacing', 'compact');
    for topic = members'
        rows = data(data.topic == topic, :);
        nexttile
        bar(rows.time, rows.rate, 1)
        title(topic, 'Interpreter', 'none', 'FontSize', 9)
        xlim(timeRange)
        ylim([0, 1.1 * max(rows.rate)])    % each tile has its own rate range
        grid on
    end
    title(tiles, name + ": " + dataName, 'Interpreter', 'none')
    xlabel(tiles, 'Time (s)')
    ylabel(tiles, 'Rate (Hz)')
    saveas(fig, fullfile(groupFolder, "group_" + replace(name, " ", "_") + ".png"))
    close(fig)
    fprintf('%s: %d topics\n', name, numel(members))
end

% Print the topics that are not in any group, so that they can be added.
fprintf('%d topics are not in topic_groups.csv\n', nnz(group == ""))
fprintf('  %s\n', topics(group == ""))
fprintf('Saved the plots in %s\n', outputFolder)

%% Functions that read each format
function data = readCsv(file, startTime)
    % The robot's .csv log already has a rate for each topic about every 3 s.
    csvLog = readtable(file, 'TextType', 'string', 'Delimiter', ',');
    csvLog.time = seconds(csvLog.wall_time - startTime);
    data = csvLog(:, ["topic", "time", "rate_hz"]);
    data.Properties.VariableNames = ["topic", "time", "rate"];
end

function data = readHzLogs(folder)
    % Each file is the output of "ros2 topic hz" for one topic.
    files = dir(fullfile(folder, 'hz_*.log'));
    if isempty(files)
        error('No hz_*.log files found in %s', folder)
    end

    data = table();
    for i = 1:numel(files)
        % The file names have "_" in place of "/", so the exact topic name is
        % lost. hz__imu_data_raw.log becomes imu_data_raw.
        topic = string(extractBetween(files(i).name, 'hz__', '.log'));
        logText = fileread(fullfile(folder, files(i).name));

        % About once per second, hz prints the average rate and the window (the
        % number of messages counted so far). Find every one of each:
        %   (?<=average rate: )\S+   the text right after "average rate: "
        %   (?<=window: )\d+         the digits right after "window: "
        average = str2double(regexp(logText, '(?<=average rate: )\S+', 'match'))';
        window  = str2double(regexp(logText, '(?<=window: )\d+', 'match'))';

        if isempty(average)
            time = 0;    % nothing was printed, so the topic was silent
            rate = 0;
        elseif window(end) < 10000
            % The printed average covers everything since the first message. To
            % get the rate in each report, divide the new messages since the
            % last report by the time since the last report.
            time = window ./ average;    % messages / (messages per second) = seconds
            rate = diff([0; window]) ./ diff([0; time]);
        else
            % The window stops growing at 10000, so new messages can no longer
            % be counted. Plot the printed average, and estimate the times from
            % the usual time between reports before the window filled up.
            time = window ./ average;
            step = median(diff(time(window < 10000)));
            time = step * (1:numel(window))';
            rate = average;
        end

        topic = repmat(topic, numel(time), 1);    % same name on every row
        data = [data; table(topic, time, rate)];
    end
end
