function [startTime, endTime] = sharedTimeRange(logFile)
% sharedTimeRange - finds the first and last clock times in a recording.
%
% A recording is every process and topic log in the same date folder, such as
% 12-15-2026. Both plotting scripts use startTime as 0 s, so their plots line up.

[~, dateFolder] = fileparts(fileparts(logFile));
logs = [dir(fullfile('..', '*', 'Data Files', dateFolder, 'proc_by_cpu_*.csv'))
        dir(fullfile('..', '*', 'Data Files', dateFolder, 'topic_rates_*.csv'))];

times = [];
for i = 1:numel(logs)
    log = readtable(fullfile(logs(i).folder, logs(i).name), 'Delimiter', ',');
    times = [times; log{:, 1}];    % the first column is the date and time
end
startTime = min(times);
endTime   = max(times);
end
