% plotRos2Hz.m - publishing-frequency plots for the ROS2 topics in Leo Rover
% `ros2 topic hz` logs.
%
% Plotting only. read_hz_logs.py turns the hz_*.log files into a .mat
% (Workspace\<exp>.mat); this script reads it and writes PNGs to
% <plotsDir>\<exp>\: <topic>\ (per-topic figures), session_<label>\ (per-run
% figures), comparison\ (cross-run figures) and summary.csv. plotsDir is set
% under SETTINGS. Step-by-step instructions: README.txt. A relative matFile
% resolves against this script's own folder (Leo Rover
% Files\Topic Frequency Pipeline\), so it works from any MATLAB folder.
%
% Overview of the script:
%   PLOTS / SETTINGS   - the only part you normally edit
%   what to make       - checks plotsToMake and turns it into on/off flags
%   load               - reads the .mat written by read_hz_logs.py
%   compute            - per run and topic: de-cumulated rates, timing
%                        quality, RTF normalization, cross-run statistics
%   summary            - console tables and summary.csv
%   style              - colours, theme detection, shared labels
%   1-10               - one block per plot type
%   local functions    - the maths (topicSeries, welchTest, mannWhitneyU)
%                        and small drawing/saving helpers
%
% .mat contents used here (one row per run, one column per topic):
%   labels, source, condition   {run}         run label / 'sim'|'pi'|... / ...
%   topics                      {topic}       canonical names, e.g. '/odom'
%   data                        {run, topic}  M x 6 [reportIdx, avgRate_hz,
%                                             min_s, max_s, std_s, window]
%   present, isSilent, hadWarning, hadShutdownErr, saturated  [run, topic]
%
% Terms used below:
%   report      = one "average rate / min max std dev window" pair, printed
%                 by ros2 topic hz about once a second
%   window      = message intervals in hz's ring buffer (cap 10000). Below the
%                 cap it holds EVERY interval since the first message, so each
%                 report is a CUMULATIVE average from t = 0
%   tEst        = estimated time since the first message = window / avgRate
%                 (exact while unsaturated: hz's average is window / sum of
%                 intervals, so window / average = sum of intervals)
%   de-cumulated (interval) rate = growth of window / growth of tEst between
%                 two reports: the rate during that one ~1 s interval
%   saturated   = window at the cap: reports become rolling averages over the
%                 last 10000 intervals and can no longer be de-cumulated
%   RTF         = Gazebo real-time factor = measured /clock rate / simStepHz
%   CV          = coefficient of variation of the message period (std / mean)
%   stall factor= longest gap / mean period (1 = perfectly regular)

% ---------------------------------------------------------------- PLOTS
% Which plots to make in this run. Delete or %-out a line to skip it;
% {'all'} makes all 10 plots. Not case-sensitive. See README.txt,
% "READING THE PLOTS", for how to interpret each one.
plotsToMake = { ...
    % --- Per-topic plots (<plotsDir>\<exp>\<topic>\) ---
    'topicRate'           % <topic>_rate.png: de-cumulated interval rate +
                          %   cumulative average rate, one tile per run
    'topicPeriod'         % <topic>_period.png: inter-message period (ms),
                          %   +/-1 std band, and min/max envelope, per run
    'topicCumulative'     % <topic>_messages.png: cumulative messages vs.
                          %   estimated elapsed time, one line per run
    % --- Per-run / session plots (<plotsDir>\<exp>\session_<label>\) ---
    'sessionRateGrid'     % session_<label>_rate.png: topicRate tiles for
                          %   every active topic in a run (per-topic y-axis)
    'sessionTrafficShare' % session_<label>_share.png: total msgs/s share by
                          %   topic and grouped by node/subsystem (topicGroups)
    % 'sessionSummary'    % session_<label>_summary.png: sorted log-Hz bar
                          %   chart of all topics (including silent 0 Hz)
    % 'sessionJitterMap'  % session_<label>_jitter.png: frequency (log Hz)
                          %   vs. jitter CV (%), sized/colored by stall factor
    % --- Cross-run comparison plots (<plotsDir>\<exp>\comparison\) ---
    'trialCompare'        % compare_rates.png: grouped log-Hz rates + % delta
                          %   vs. baseline (raw wall-clock & RTF-normalized)
    'ratioHeatmap'        % compare_ratio_heatmap.png: topics x runs heatmap
                          %   of log2(rate / baseline); red = faster, blue = slower
    % 'jitterCompare'     % compare_jitter.png: CV (%) and stall factor
                          %   (max/mean period) compared across runs
    };

% ------------------------------------------------------------- SETTINGS
matFile     = fullfile('Workspace', 'sim_study.mat');  % from read_hz_logs.py
plotsDir    = ['C:\Users\nidro\Desktop\CUA Folders\' ...  % where all plots are saved
    'CUA--Fifth Semester, Junior\Research\Leo Rover Plots\Topic Rate Plots'];
outDir      = '';           % '' = <plotsDir>\<matFile name>; one subfolder per topic,
                            % one per session (run) and comparison\ inside it
saveFigures = true;         % write PNGs (200 dpi)
closeFigures = false;       % true = close each figure once its PNG is written
                            % (use for experiments with dozens of topics)
exportSummaryCsv = true;    % also write the console tables to <outDir>\summary.csv
topicFilter = {};           % {} = all topics; {'/odom'} = that topic only;
                            % case-insensitive substring match, e.g. {'camera'}
excludeTopics = {};         % topics left out of every plot and table (exact
                            % name, case-insensitive), e.g. {'/rosout'}
shareExcludeTopics = {};    % topics left out of sessionTrafficShare only, e.g.
                            % {'/clock', '/cmd_vel'} to see sensor traffic share
                            % without the simulator clock / flooded cmd_vel
baselineRun = 'stationary'; % reference run for trialCompare / ratioHeatmap:
                            % an index (1, 2, ...), a label substring or run
                            % condition, or 'expected' (= expectedHz); no
                            % match -> run 1
simStepHz   = 1000;         % nominal Gazebo physics step = /clock rate at RTF 1 (Hz)
useSimNorm  = true;         % RTF-normalize sim runs that have an active /clock:
                            % RTF = /clock rate / simStepHz, sim rate = rate / RTF
windowCap   = 10000;        % ros2 topic hz ring-buffer size (its --window default)
expectedHz  = struct();     % optional nominal rates (Hz), drawn as dotted green
                            % lines and usable as the baseline. Either a cell of
                            % {topic, Hz} pairs:
                            %   expectedHz = {'/odom', 20; '/imu/data_raw', 100;
                            %                 '/camera/image_raw', 30};
                            % or a struct keyed by the topic's file-safe name:
                            %   expectedHz = struct('odom', 20, 'imu_data_raw', 100);
% Topic -> ROS2 node / subsystem groups, used by sessionTrafficShare and the
% summary tables. Column 1 is an exact topic name or a substring (an exact
% match wins, then the first matching row); unmatched topics go to 'Other'.
topicGroups = { ...
    '/clock',               'Sim Clock (Gazebo)'; ...
    '/joint_states',        'Drive / Joints'; ...
    '/cmd_vel',             'Velocity Control'; ...
    '/imu/data_raw',        'IMU / Sensing'; ...
    '/odom',                'Odometry (odom_filter)'; ...
    '/tf',                  'TF / State (robot_state_pub + odom)'; ...
    '/tf_static',           'TF / State (robot_state_pub + odom)'; ...
    '/camera/image_raw',    'Camera / Vision'; ...
    '/camera/camera_info',  'Camera / Vision'; ...
    % Nav2 stack (simulation runs with navigation running)
    '/imu',                 'IMU / Sensing'; ...
    '/scan',                'Lidar / Sensing'; ...
    'costmap',              'Nav2 Costmaps'; ...
    'transition_event',     'Nav2 Lifecycle'; ...
    '/bond',                'Nav2 Lifecycle'; ...
    '/amcl_pose',           'Localization (AMCL)'; ...
    '/particle_cloud',      'Localization (AMCL)'; ...
    'plan',                 'Nav2 Planning / Control'; ...
    'traject',              'Nav2 Planning / Control'; ...
    '/behavior_tree_log',   'Nav2 Planning / Control'; ...
    '/diagnostics',         'ROS2 Infrastructure'; ...
    '/rosout',              'ROS2 Infrastructure'; ...
    '/parameter_events',    'ROS2 Infrastructure'; ...
    };

%% ----------------------------------------------------------- what to make
% Normalise plotsToMake to a lowercase column of names.
validPlots = {'topicRate','topicPeriod','topicCumulative','sessionRateGrid', ...
    'sessionTrafficShare','sessionSummary','sessionJitterMap','trialCompare', ...
    'ratioHeatmap','jitterCompare'};
req = lower(cellstr(string(plotsToMake(:))));
if isempty(req)
    error('plotRos2Hz:nothingToPlot', 'plotsToMake is empty: nothing to plot.');
end
% 'all' expands to every valid plot name.
if any(strcmp(req, 'all')), req = lower(validPlots(:)); end
% Catch typos: anything requested that isn't a known plot name is an error.
bad = setdiff(req, lower(validPlots));
if ~isempty(bad)
    error('plotRos2Hz:unknownPlot', 'Unknown plot name(s): %s.\nValid names: %s, or ''all''.', ...
        strjoin(bad, ', '), strjoin(validPlots, ', '));
end
% want.<plotName> = true/false for each plot, used by the "if want.X" blocks.
for v = validPlots, want.(v{1}) = ismember(lower(v{1}), req); end

%% ------------------------------------------------------------------ load
% Folder of this script (falls back to the current folder when the code is
% run as a selection rather than as a file).
here = fileparts(mfilename('fullpath'));
if isempty(here), here = pwd; end
% A relative matFile (no drive letter or leading slash) is taken relative
% to this script's folder, not to MATLAB's current folder.
if isempty(regexp(matFile, '^([A-Za-z]:)?[\\/]', 'once')), matFile = fullfile(here, matFile); end
% Experiment name = .mat filename without extension; used for the output folder.
[~, expName] = fileparts(matFile);
if isempty(outDir), outDir = fullfile(plotsDir, expName); end

% Load the variables written by read_hz_logs.py. Cell arrays become column
% cellstr; the run x topic arrays are reshaped explicitly because a 1-run or
% 1-topic experiment would otherwise lose a dimension.
M0 = load(matFile);
labels    = cellstr(M0.labels(:));     nRuns   = numel(labels);
source    = lower(cellstr(M0.source(:)));
condition = lower(cellstr(M0.condition(:)));
topics    = cellstr(M0.topics(:));     nTopics = numel(topics);
data      = reshape(M0.data, nRuns, nTopics);
asMat = @(x) logical(reshape(x, nRuns, nTopics));
present = asMat(M0.present);   isSilent = asMat(M0.isSilent);
hadWarn = asMat(M0.hadWarning);  hadRcl = asMat(M0.hadShutdownErr);

% topic selection
% sel(j) = true if topic j is plotted. excludeTopics drops exact names;
% topicFilter keeps substring matches. sfx marks session / comparison
% figures (and summary.csv) made from a subset of topics.
sel = true(nTopics, 1);
if ~isempty(excludeTopics), sel = sel & ~ismember(lower(topics), lower(cellstr(excludeTopics))); end
if isempty(topicFilter)
    sfx = '';
else
    topicFilter = cellstr(topicFilter);  hit = false(nTopics, 1);
    % Each filter entry selects every topic whose name contains it.
    for f = topicFilter(:).'
        m = contains(topics, f{1}, 'IgnoreCase', true);
        % A filter that matches nothing is probably a typo: stop and list
        % the available topic names.
        if ~any(m)
            error('plotRos2Hz:noTopic', 'topicFilter ''%s'' matches no topic. Available topics:\n  %s', ...
                f{1}, strjoin(topics, '\n  '));
        end
        hit = hit | m;
    end
    sel = sel & hit;
    % One topic selected -> suffix is its name; several -> '_selected'.
    if nnz(sel) == 1, sfx = ['_' topicSafe(topics{sel})]; else, sfx = '_selected'; end
    fprintf('topicFilter selected %d topic(s): %s\n', nnz(sel), strjoin(topics(sel), ', '));
end
selIdx = find(sel).';
filtered = ~isempty(sfx);
% Subsystem group of every topic, and a fixed colour per group.
grp = assignGroups(topics, topicGroups);
gList = unique([topicGroups(:, 2); {'Other'}], 'stable');
expHz = expectedRates(expectedHz, topics);         % NaN = no expected rate
hasExpected = any(~isnan(expHz));

% baseline + which cross-run plots can be made
% baseIdx = run index of the baseline, or 0 for "expectedHz".
if nRuns >= 2, baseIdx = resolveBaseline(baselineRun, labels, condition); else, baseIdx = 1; end
if baseIdx == 0 && ~hasExpected
    fprintf('note: baselineRun = ''expected'' but expectedHz is empty; using run 1 (%s)\n', labels{1});
    baseIdx = 1;
end
% A single run can only be compared against expectedHz.
if nRuns < 2 && hasExpected, baseIdx = 0; end
cross = {'trialCompare', 'ratioHeatmap', 'jitterCompare'};
for v = cross
    % jitterCompare has no baseline: it needs at least two runs to compare.
    need2 = strcmp(v{1}, 'jitterCompare') || ~hasExpected;
    if want.(v{1}) && nRuns < 2 && need2
        fprintf('note: %s skipped: the .mat holds only %d run (needs 2+ runs%s)\n', v{1}, nRuns, ...
            repmat(' or expectedHz', 1, double(~strcmp(v{1}, 'jitterCompare'))));
        want.(v{1}) = false;
    end
end
if baseIdx > 0, baseLabel = labels{baseIdx}; else, baseLabel = 'expectedHz'; end
fprintf('Plots: %s\n', strjoin(validPlots(cellfun(@(v) want.(v), validPlots)), ', '));

%% ------------------------------------------------------------- compute
% Series for every active (run, topic), not only the selected ones: the
% summary tables, the RTF (/clock) and the "rest of ROS2 topics" share all
% need them, and each one is only a few vector operations.
S = cell(nRuns, nTopics);
for r = 1:nRuns
    for j = 1:nTopics
        if present(r, j) && ~isSilent(r, j) && ~isempty(data{r, j})
            S{r, j} = topicSeries(data{r, j}, windowCap);
        end
    end
end

% RTF normalization per run. In Gazebo every sensor is paced by simulation
% time; when the host is loaded, /clock (nominally simStepHz) slows and
% every topic slows by the same factor in wall-clock time. Dividing by
% RTF = /clock rate / simStepHz recovers the simulation-time rate. Physical
% rover runs ('pi', 'jetson') run in real time and have no /clock: RTF = 1.
rtf = ones(nRuns, 1);
jc = find(strcmp(topics, '/clock'), 1);
fprintf('\n');
for r = 1:nRuns
    if useSimNorm && ~isempty(jc) && ~isempty(S{r, jc}) && ismember(source{r}, {'sim', 'unknown'})
        rtf(r) = S{r, jc}.trueRate / simStepHz;
        fprintf('%s: source %s, condition %s, RTF = /clock %.2f Hz / %g Hz = %.4f\n', labels{r}, ...
            source{r}, condition{r}, S{r, jc}.trueRate, simStepHz, rtf(r));
    else
        fprintf('%s: source %s, condition %s, RTF = 1 (no active /clock or not a sim run)\n', ...
            labels{r}, source{r}, condition{r});
    end
    for j = 1:nTopics
        if ~isempty(S{r, j})
            S{r, j}.simRate = S{r, j}.trueRate / rtf(r);
            S{r, j}.simSteadyRate = S{r, j}.steadyRate / rtf(r);
        end
    end
end
% Show the RTF-normalized layers only when they differ from the raw ones.
showNorm = useSimNorm && any(abs(rtf - 1) > 1e-6);
heatNorm = useSimNorm && (max(rtf) - min(rtf) > 1e-6 || (baseIdx == 0 && showNorm));

% Topic x run matrices used by the tables and the comparison plots:
% rate 0 = silent, NaN = no log for that (run, topic).
RATE = NaN(nTopics, nRuns);  SIMR = RATE;  CVp = RATE;  STALL = RATE;  MAXP = RATE;
for r = 1:nRuns
    for j = 1:nTopics
        if ~isempty(S{r, j})
            s = S{r, j};
            RATE(j, r) = s.trueRate;  SIMR(j, r) = s.simRate;  CVp(j, r) = s.cvPct;
            STALL(j, r) = s.stallFactor;  MAXP(j, r) = s.maxPeriod_ms;
        elseif present(r, j)
            RATE(j, r) = 0;  SIMR(j, r) = 0;
        end
    end
end
% Baseline rate per topic: a run's measured rate or the expected rate. The
% expected rates are nominal sim-time rates, so they serve as both the raw
% and the RTF-normalized baseline.
if baseIdx > 0, baseRaw = RATE(:, baseIdx);  baseSim = SIMR(:, baseIdx);
else,           baseRaw = expHz;             baseSim = expHz;
end
% Runs compared against the baseline (all runs when the baseline is expectedHz).
cmpRuns = setdiff(1:nRuns, baseIdx);

%% ------------------------------------------------------------- summary
% Table 1: one row per (run, selected topic present in that run).
fmt = @(v, f) fmtNum(v, f);
hdr1 = {'Run', 'Topic', 'Group', 'Reports', 'Messages', 'True Hz', 'Steady Hz', 'Sim-Time Hz', ...
        'Mean ms', 'Min ms', 'Max ms', 'Std ms', 'CV %', 'Stall x', 'Drift %', 'Flags'};
T1 = cell(0, numel(hdr1));
for r = 1:nRuns
    jj = find(present(r, :).' & sel);
    [~, o] = sort(RATE(jj, r), 'descend');  jj = jj(o);    % silent (0 Hz) last
    Tr = cell(numel(jj), numel(hdr1));
    for q = 1:numel(jj)
        j = jj(q);  s = S{r, j};
        % Flags: SAT = window saturated, WARN = "not published yet" at
        % start, RCL = rcl shutdown error, BURSTY = back-to-back messages.
        fl = {};
        if isempty(s), fl{end+1} = 'SILENT'; end %#ok<SAGROW>
        if ~isempty(s) && s.saturated, fl{end+1} = 'SAT'; end %#ok<SAGROW>
        if hadWarn(r, j), fl{end+1} = 'WARN'; end %#ok<SAGROW>
        if hadRcl(r, j),  fl{end+1} = 'RCL'; end %#ok<SAGROW>
        if ~isempty(s) && s.isBursty, fl{end+1} = 'BURSTY'; end %#ok<SAGROW>
        if isempty(s)
            Tr(q, :) = [{labels{r}, topics{j}, grp{j}, '0', '0', '0'}, repmat({'-'}, 1, 9), {strjoin(fl, ' ')}];
        else
            % Messages: exact (window + 1) unless saturated, then estimated (~).
            if s.saturated, msg = sprintf('~%.0f', s.nMsgs); else, msg = sprintf('%.0f', s.nMsgs); end
            Tr(q, :) = {labels{r}, topics{j}, grp{j}, sprintf('%d', numel(s.avgRate)), msg, ...
                fmt(s.trueRate, '%.2f'), fmt(s.steadyRate, '%.2f'), fmt(s.simRate, '%.2f'), ...
                fmt(s.meanPeriod_ms, '%.1f'), fmt(s.minPeriod_ms, '%.0f'), fmt(s.maxPeriod_ms, '%.0f'), ...
                fmt(s.stdPeriod_ms, '%.1f'), fmt(s.cvPct, '%.1f'), fmt(s.stallFactor, '%.2f'), ...
                fmt(s.driftPct, '%+.1f'), strjoin(fl, ' ')};
        end
    end
    fprintf('\n%s (RTF %.4f): %d active, %d silent selected topics\n', labels{r}, rtf(r), ...
        nnz(~cellfun(@isempty, S(r, jj))), nnz(cellfun(@isempty, S(r, jj))));
    printTable(hdr1(2:end), Tr(:, 2:end), [1 2 15]);
    T1 = [T1; Tr]; %#ok<AGROW>
end

% Table 2: each compared run vs the baseline, per selected topic. The tests
% use the de-cumulated interval rates (unsaturated intervals only), which are
% the closest thing to independent samples that the hz output allows.
hdr2 = {'Run', 'Baseline', 'Topic', 'Base Hz', 'Run Hz', 'Raw Ratio', '% Delta', 'RTF-Norm Ratio', ...
        'RTF-Norm % Delta', 'Welch p', 'Welch p (RTF-norm)', 'Mann-Whitney p', 'n run/base', 'Notes'};
T2 = cell(0, numel(hdr2));
if nRuns >= 2 || baseIdx == 0
    for r = cmpRuns
        % Topics with a log in this run and a baseline value, skipping
        % those silent in both (nothing to compare).
        jj = find(present(r, :).' & sel & ~isnan(baseRaw) & (RATE(:, r) > 0 | baseRaw > 0));
        for j = jj.'
            raw = RATE(j, r) / baseRaw(j);  nrm = SIMR(j, r) / baseSim(j);
            if ~(baseRaw(j) > 0), raw = NaN;  nrm = NaN; end
            pW = NaN;  pWn = NaN;  pU = NaN;  nTxt = '-';  note = {};
            if baseIdx > 0 && ~isempty(S{r, j}) && ~isempty(S{baseIdx, j})
                x = S{r, j}.instVals;  y = S{baseIdx, j}.instVals;
                nTxt = sprintf('%d/%d', numel(x), numel(y));
                if numel(x) >= 3 && numel(y) >= 3
                    pW  = welchTest(x, y);
                    pWn = welchTest(x / rtf(r), y / rtf(baseIdx));
                    pU  = mannWhitneyU(x, y);
                    if min(numel(x), numel(y)) < 5, note{end+1} = 'n<5'; end %#ok<SAGROW>
                else
                    note{end+1} = 'too few intervals for tests'; %#ok<SAGROW>
                end
                if S{r, j}.saturated || S{baseIdx, j}.saturated
                    note{end+1} = 'saturated: tests use pre-saturation intervals only'; %#ok<SAGROW>
                end
            end
            if isempty(S{r, j}), note{end+1} = 'silent in run'; end %#ok<SAGROW>
            if baseRaw(j) == 0,  note{end+1} = 'silent in baseline'; end %#ok<SAGROW>
            T2(end+1, :) = {labels{r}, baseLabel, topics{j}, fmt(baseRaw(j), '%.2f'), fmt(RATE(j, r), '%.2f'), ...
                fmt(raw, '%.3f'), fmt((raw - 1) * 100, '%+.1f'), fmt(nrm, '%.3f'), fmt((nrm - 1) * 100, '%+.1f'), ...
                fmt(pW, '%.3g'), fmt(pWn, '%.3g'), fmt(pU, '%.3g'), nTxt, strjoin(note, '; ')}; %#ok<SAGROW>
        end
    end
    fprintf('\nComparison vs baseline %s (raw = wall-clock; RTF-norm = simulation time)\n', baseLabel);
    printTable(hdr2([1 3:end]), T2(:, [1 3:end]), [1 2 13]);
end
if exportSummaryCsv
    if ~isfolder(outDir), mkdir(outDir); end
    csvFile = fullfile(outDir, ['summary' sfx '.csv']);
    fid = fopen(csvFile, 'w');
    writeCsv(fid, 'Per-run topic summary', hdr1, T1);
    if ~isempty(T2), fprintf(fid, '\n');  writeCsv(fid, ['Comparison vs baseline ' baseLabel], hdr2, T2); end
    fclose(fid);
    fprintf('\nWrote %s\n', csvFile);
end

%% ----------------------------------------------------------- style
% Line colours for runs / groups (RGB 0-255, scaled to 0-1 below); the same
% list as plotRos2Procs.m so both pipelines look alike.
clist = [220  20  60;   % Crimson
          65 105 225;   % Royal Blue
          50 205  50;   % Lime Green
         218 165  32;   % Goldenrod
           0 191 255;   % Deep Sky Blue
         255 255 255;   % White (dark theme) / Tomato (light theme)
         186  85 211;   % Medium Orchid
         255 140   0;   % Dark Orange
         112 128 144;   % Slate Gray
          60 179 113;   % Medium Sea Green
         255   0 255;   % Magenta
         255 255   0] / 255;  % Yellow (dark theme) / Olive (light theme)
% Detect whether MATLAB is using a dark theme by opening a hidden figure.
% Older MATLAB versions have no Theme property; the try/catch then just
% leaves isDark = false (light).
isDark = false;    % figures follow MATLAB's theme (the first figure of a
try                % session can report it wrongly, so probe twice)
    for f0 = 1:2
        fp = figure('Visible', 'off');  axes(fp);  drawnow
        isDark = strcmpi(fp.Theme.BaseColorStyle, 'dark');  close(fp);
    end
catch
end
% White and yellow are unreadable on a white background: swap them for
% Tomato and Olive in the light theme.
if ~isDark, clist(6,:) = [255 99 71]/255;  clist(12,:) = [128 128 0]/255; end
% If there are more runs/groups than colours, extend with MATLAB's lines().
nNeed = max(nRuns, numel(gList));
if nNeed > size(clist, 1), clist = [clist; lines(nNeed - size(clist, 1))]; end
% col(i) = colour number i, wrapping around the list.
col = @(i) clist(mod(i-1, size(clist, 1)) + 1, :);
gcol = @(g) col(find(strcmp(gList, g), 1));       % colour of a topic group
% Fixed colours: bar = de-cumulated interval rate, first = first report (a
% cumulative warm-up value), sat = window-saturated (amber), avg = reported
% cumulative average, ink = black/white depending on the theme.
sty.bar   = [0.00 0.45 0.74];  sty.first   = [0.55 0.75 0.90];
sty.sat   = [0.96 0.70 0.20];  sty.satEdge = [0.62 0.40 0.00];
sty.gray  = [0.5 0.5 0.5];     sty.edge    = [0.00 0.25 0.45];
sty.avg   = [0.85 0.33 0.10];  sty.exp     = [0.20 0.63 0.17];
sty.ink   = [0 0 0];           sty.inkName = 'black';
if isDark, sty.ink = [1 1 1];  sty.inkName = 'white'; end    % lines that must contrast
sty.life = 0.15 + 0.7 * sty.ink;                              % with the background
sty.rest = [0.55 0.55 0.55];                                  % "rest of ROS2 topics"
% Diverging colormap for the ratio heatmap: blue (< 1x) -> white -> red (> 1x).
nh = 128;  u = linspace(0, 1, nh).';
blue = [0.13 0.40 0.67];  red = [0.70 0.09 0.17];
divMap = [blue + (1 - blue) .* u; 1 - (1 - red) .* u(2:end)];
% Sequential colormap for stall factors: pale yellow -> orange -> dark red.
seqMap = interp1([0 0.5 1], [1.00 0.93 0.62; 0.96 0.55 0.20; 0.60 0.05 0.12], linspace(0, 1, 256).');
% Shared subtitle for the rate figures and the time-axis label. Topics are
% probed one after another, so time is "in this topic's monitor window",
% never a clock shared across topics.
rateSub = {['bars = de-cumulated rate per report interval (window growth / time growth); light first bar = ' ...
            'cumulative warm-up; amber = window saturated at ' num2str(windowCap) ' (rolling average shown)'], ...
           sprintf(['orange = reported cumulative average; dashed %s = post-warmup steady-state rate; ' ...
            'dotted green = expectedHz'], sty.inkName), ...
           'topics are captured one after another, not simultaneously: time axes are not aligned across topics'};
xlab = "Estimated elapsed time in monitor window (s)";
% Count of PNGs written per plot key, reported at the end.
nSaved = 0;  cnt = struct();  for v = validPlots, cnt.(v{1}) = 0; end
% Topics with at least one active run: silent-everywhere topics have
% nothing to draw in the per-topic and comparison plots.
activeAny = any(~cellfun(@isempty, S), 1).';
nDead = nnz(sel & any(present, 1).' & ~activeAny);
if nDead && (want.topicRate || want.topicPeriod || want.topicCumulative || want.trialCompare)
    fprintf('note: %d selected topic(s) are silent in every run; they get no per-topic or comparison plots\n', nDead);
end
perTopic = find(sel & activeAny).';

%% ---------------------------------------------- 1. <topic>_rate.png
% One figure per topic, one tile per run in which it was logged: the
% de-cumulated interval rate under the reported cumulative average. All
% tiles share one y-axis so the runs can be compared directly.
if want.topicRate
    for j = perTopic
        rr = find(present(:, j)).';
        yMax = rateAxisMax(S(rr, j), expHz(j));
        nc = min(4, numel(rr));  nrow = ceil(numel(rr) / nc);
        fig = figure('Name', ['Rate - ' topics{j}], 'Position', [100 100 560 + 340*(nc-1) 460 + 250*(nrow-1)]);
        tl = tiledlayout(fig, nrow, nc, 'TileSpacing', 'compact', 'Padding', 'compact');
        title(tl, "Publishing rate per report interval: " + topics{j}, 'Interpreter', 'none')
        subtitle(tl, rateSub, 'Interpreter', 'none', 'FontSize', 8)
        xlabel(tl, xlab);  ylabel(tl, "Messages per second (Hz)")
        first = true;
        for r = rr
            ax = nexttile(tl);
            if isempty(S{r, j}), silentTile(ax, labels{r}, sty); continue, end
            s = S{r, j};
            h = drawRateTile(ax, s, yMax, expHz(j), sty);
            title(ax, sprintf('%s: %.2f Hz (steady %.2f Hz)', labels{r}, s.trueRate, s.steadyRate), ...
                'Interpreter', 'none')
            % Simulation-time equivalent when this run's clock was slowed.
            if showNorm && rtf(r) ~= 1
                subtitle(ax, sprintf('RTF %.3f %s sim-time %.1f Hz', rtf(r), char(8594), s.simRate), 'FontSize', 8)
            end
            % One legend, on the first drawn tile.
            if first, legend(ax, h, 'Location', 'southeast', 'FontSize', 7);  first = false; end
        end
        [nSaved, cnt] = saveFig(fig, saveFigures, closeFigures, fullfile(outDir, topicSafe(topics{j})), ...
            [topicSafe(topics{j}) '_rate'], nSaved, cnt, 'topicRate');
    end
end

%% -------------------------------------------- 2. <topic>_period.png
% One figure per topic, one tile per run: the inter-message period in ms.
% ros2 topic hz reports min / max / std of the intervals in its window;
% while unsaturated these are cumulative since the first message, so a
% single stall stays visible as a step in the max line for the whole run.
if want.topicPeriod
    for j = perTopic
        rr = find(present(:, j)).';
        % Shared y top: largest max period or mean + std over the runs.
        yTop = 0;
        for r = rr
            if ~isempty(S{r, j})
                s = S{r, j};  yTop = max([yTop; 1000 * s.max_s; 1000 ./ s.avgRate + 1000 * s.std_s]);
            end
        end
        yTop = niceCeil(1.08 * max(yTop, 1e-3));
        nc = min(4, numel(rr));  nrow = ceil(numel(rr) / nc);
        fig = figure('Name', ['Period - ' topics{j}], 'Position', [100 100 560 + 340*(nc-1) 460 + 250*(nrow-1)]);
        tl = tiledlayout(fig, nrow, nc, 'TileSpacing', 'compact', 'Padding', 'compact');
        title(tl, "Inter-message period: " + topics{j}, 'Interpreter', 'none')
        subtitle(tl, {sprintf(['line = mean period 1000 / average rate; band = %c1 std dev (clipped at 0); ' ...
            'steps = min and max period in hz''s window'], 177), ...
            ['window is cumulative until it saturates (amber background = rolling ' num2str(windowCap) ...
            '-interval window); min 0 ms = back-to-back (bursty) delivery']}, 'Interpreter', 'none', 'FontSize', 8)
        xlabel(tl, xlab);  ylabel(tl, "Period between messages (ms)")
        first = true;
        for r = rr
            ax = nexttile(tl);
            if isempty(S{r, j}), silentTile(ax, labels{r}, sty); continue, end
            s = S{r, j};  t = s.tEst;  mp = 1000 ./ s.avgRate;  sd = 1000 * s.std_s;
            hold(ax, 'on')
            shadeSat(ax, t, s.satMask, yTop, sty);
            hb = drawBand(ax, t, max(mp - sd, 0), mp + sd, true(size(t)), sty.bar, 0.25);
            h1 = plot(ax, t, mp, '-', 'Color', sty.bar, 'LineWidth', 2, 'Marker', '.', 'MarkerSize', 10);
            % Negative mins (a simulated clock jumping back) are drawn at 0.
            h2 = stairs(ax, t, 1000 * max(s.min_s, 0), '-', 'Color', sty.exp, 'LineWidth', 1.1);
            h3 = stairs(ax, t, 1000 * s.max_s, '-', 'Color', sty.avg, 'LineWidth', 1.3);
            hold(ax, 'off')
            xlim(ax, [0 max(t(end), 1)]);  ylim(ax, [0 yTop]);  grid(ax, 'on');  box(ax, 'on')
            title(ax, sprintf('%s: mean %.1f ms, max %.0f ms (stall %.1f%c)', labels{r}, s.meanPeriod_ms, ...
                s.maxPeriod_ms, s.stallFactor, 215), 'Interpreter', 'none')
            if first
                hh = [h1 h2 h3];  nm = {'mean period', 'min period', 'max period'};
                if ~isempty(hb), hh = [hh hb];  nm{end+1} = sprintf('%c1 std dev', 177); end %#ok<AGROW>
                legend(ax, hh, nm, 'Location', 'northeast', 'FontSize', 7);  first = false;
            end
        end
        [nSaved, cnt] = saveFig(fig, saveFigures, closeFigures, fullfile(outDir, topicSafe(topics{j})), ...
            [topicSafe(topics{j}) '_period'], nSaved, cnt, 'topicPeriod');
    end
end

%% ------------------------------------------ 3. <topic>_messages.png
% One axes per topic: cumulative messages received vs estimated time, one
% line per run, so the slope is the rate. After the window saturates the
% true count is no longer printed; the line continues dashed using the
% rolling average x the time step (an estimate).
if want.topicCumulative
    for j = perTopic
        rr = find(present(:, j)).';
        fig = figure('Name', ['Messages - ' topics{j}], 'Position', [100 100 860 520]);
        ax = axes(fig);  hold(ax, 'on')
        h = gobjects(0);  satMarked = false;
        for r = rr
            if isempty(S{r, j})
                % Silent run: legend entry only.
                h(end+1) = plot(ax, NaN, NaN, 'x', 'Color', col(r), 'DisplayName', ...
                    sprintf('%s: silent (0 messages)', labels{r})); %#ok<SAGROW>
                continue
            end
            s = S{r, j};  un = ~s.satMask;
            % Exact part: window + 1 messages at tEst, starting from 1 at t = 0.
            h(end+1) = plot(ax, [0; s.tEst(un)], [1; s.win(un) + 1], '-', 'Color', col(r), 'LineWidth', 1.6, ...
                'Marker', '.', 'MarkerSize', 12, 'DisplayName', sprintf('%s (%.1f Hz)', labels{r}, s.trueRate)); %#ok<SAGROW>
            if s.saturated
                % Estimated continuation from the last exact point.
                k1 = find(s.satMask, 1);  kk = max(k1 - 1, 1):numel(s.tEst);
                plot(ax, s.tEst(kk), s.cumMsgs(kk), '--', 'Color', col(r), 'LineWidth', 1.3, ...
                    'Marker', '.', 'MarkerSize', 8, 'HandleVisibility', 'off');
                hx = plot(ax, s.tEst(k1), s.cumMsgs(k1), 'x', 'Color', sty.ink, 'MarkerSize', 12, 'LineWidth', 2);
                text(ax, s.tEst(k1), s.cumMsgs(k1), sprintf('  window saturates (%s)', num2str(windowCap)), ...
                    'FontSize', 8, 'VerticalAlignment', 'top');
                if ~satMarked
                    hx.DisplayName = 'window saturated (dashed = estimate)';  h(end+1) = hx; %#ok<SAGROW>
                    satMarked = true;
                else
                    hx.HandleVisibility = 'off';
                end
            end
        end
        hold(ax, 'off');  grid(ax, 'on');  box(ax, 'on');  xlim(ax, [0 inf]);  ylim(ax, [0 inf])
        title(ax, "Cumulative messages received: " + topics{j}, 'Interpreter', 'none')
        subtitle(ax, {'messages = window + 1 (exact while unsaturated); slope = publishing rate', ...
            'each run''s capture is its own ~15 s window; runs are not time-aligned'}, 'Interpreter', 'none')
        xlabel(ax, xlab);  ylabel(ax, 'Messages since first message')
        legend(ax, h, 'Location', 'northwest', 'Interpreter', 'none');
        [nSaved, cnt] = saveFig(fig, saveFigures, closeFigures, fullfile(outDir, topicSafe(topics{j})), ...
            [topicSafe(topics{j}) '_messages'], nSaved, cnt, 'topicCumulative');
    end
end

%% ------------------------------------------ 4-7. per-run session figures
% Plots 4-7 show all (selected) topics of ONE run together; one set per run.
for r = 1:nRuns
    lab = labels{r};  sesDir = fullfile(outDir, ['session_' safeName(lab)]);
    act = find(~cellfun(@isempty, S(r, :)).' & sel);        % active selected topics
    sil = find(present(r, :).' & sel & cellfun(@isempty, S(r, :)).');   % silent selected topics
    [~, o] = sort(RATE(act, r), 'descend');  act = act(o);  % fastest first

    % ---------------------------------- 4. session_<label>_rate.png
    % The topicRate tile for every active topic of this run. Each tile has
    % its own y-axis: rates span ~3 orders of magnitude (e.g. 7 Hz /odom
    % next to 450 Hz /clock), so a shared axis would flatten the slow ones.
    if want.sessionRateGrid && ~isempty(act)
        nt = numel(act);
        if nt <= 16, ncol = min(4, nt); else, ncol = 6; end
        nrow = ceil(nt / ncol);
        fig = figure('Name', ['Rates - ' lab], 'Position', [40 40 300*ncol + 160 min(2600, 175*nrow + 190)]);
        tl = tiledlayout(fig, nrow, ncol, 'TileSpacing', 'compact', 'Padding', 'compact');
        title(tl, "Publishing rate per report interval, all topics: " + lab, 'Interpreter', 'none')
        subtitle(tl, [rateSub(1:2), {[rateSub{3} '; tiles sorted by rate, each with its own y-axis']}], ...
            'Interpreter', 'none', 'FontSize', 8)
        xlabel(tl, xlab);  ylabel(tl, "Messages per second (Hz)")
        for q = 1:nt
            j = act(q);  s = S{r, j};
            ax = nexttile(tl);
            drawRateTile(ax, s, rateAxisMax(S(r, j), expHz(j)), expHz(j), sty);
            title(ax, sprintf('%s (%.1f Hz, CV %.0f%%)', topics{j}, s.trueRate, s.cvPct), ...
                'Interpreter', 'none', 'FontSize', 8 + 1 * (nt <= 8))
            if nt > 16, ax.FontSize = 7; end
        end
        [nSaved, cnt] = saveFig(fig, saveFigures, closeFigures, sesDir, ['session_' safeName(lab) '_rate' sfx], ...
            nSaved, cnt, 'sessionRateGrid');
    end

    % ------------------------------- 5. session_<label>_share.png
    % Share of the run's total published message traffic (msgs/s). Left:
    % per topic; right: summed per subsystem group (topicGroups). Like the
    % capacity plot of plotRos2Procs.m, unselected topics are merged into a
    % gray "rest of ROS2 topics" bar when topicFilter is set.
    if want.sessionTrafficShare
        % Every active, non-excluded topic counts towards the total.
        pool = find(~cellfun(@isempty, S(r, :)).' & ~ismember(lower(topics), lower(cellstr(excludeTopics))));
        shx = ismember(lower(topics(pool)), lower(cellstr(shareExcludeTopics)));
        dropped = pool(shx);  pool = pool(~shx);
        mine = pool(sel(pool));  rest = pool(~sel(pool));
        if ~isempty(mine)
            vals = RATE(mine, r);  names = topics(mine);  gnames = grp(mine);
            colors = cell2mat(cellfun(gcol, gnames, 'UniformOutput', false));
            if ~isempty(rest)
                vals = [vals; sum(RATE(rest, r))];  names{end+1} = 'rest of ROS2 topics';  %#ok<SAGROW>
                gnames{end+1} = 'rest of ROS2 topics';  colors = [colors; sty.rest]; %#ok<AGROW>
            end
            total = sum(vals);
            % Group sums, in gList order, then the rest bar.
            [ug, ~, gi] = unique(gnames, 'stable');
            gv = accumarray(gi, vals);
            gc = cell2mat(cellfun(@(g) pickColor(g, gcol, sty.rest), ug, 'UniformOutput', false));
            nb = max(numel(vals), numel(gv));
            fig = figure('Name', ['Traffic share - ' lab], 'Position', [60 60 1350 min(2400, max(460, 24*nb + 220))]);
            tl = tiledlayout(fig, 1, 5, 'TileSpacing', 'compact', 'Padding', 'compact');
            title(tl, sprintf('Share of published message traffic: %s (total %.1f msgs/s)', lab, total), ...
                'Interpreter', 'none')
            st = {'bar = run-wide average rate (msgs/s) and its % of the total; colours = subsystem group (topicGroups)', ...
                  'topics were captured one after another, so the total sums separate ~15 s windows'};
            if ~isempty(dropped)
                st{end+1} = ['excluded by shareExcludeTopics: ' strjoin(arrayfun(@(k) sprintf('%s (%.1f Hz)', ...
                    topics{k}, RATE(k, r)), dropped(:).', 'UniformOutput', false), ', ')];
            end
            subtitle(tl, st, 'Interpreter', 'none', 'FontSize', 8)
            % --- left: per topic
            ax = nexttile(tl, [1 3]);
            hbarShare(ax, vals, names, colors, total, sty);
            xlabel(ax, 'Messages per second');  title(ax, 'Per topic', 'FontWeight', 'normal')
            % --- right: per group
            ax2 = nexttile(tl, [1 2]);
            hbarShare(ax2, gv, ug, gc, total, sty);
            xlabel(ax2, 'Messages per second');  title(ax2, 'Per ROS2 node / subsystem group', 'FontWeight', 'normal')
            [nSaved, cnt] = saveFig(fig, saveFigures, closeFigures, sesDir, ['session_' safeName(lab) '_share' sfx], ...
                nSaved, cnt, 'sessionTrafficShare');
        end
    end

    % ------------------------------ 6. session_<label>_summary.png
    % Every selected topic's run-wide rate on a log10 axis (silent topics
    % listed at the bottom in gray). A second panel shows the RTF-normalized
    % simulation-time rate when this run's clock was slowed.
    if want.sessionSummary && (~isempty(act) || ~isempty(sil))
        twoPanel = showNorm && abs(rtf(r) - 1) > 1e-6 && ~isempty(act);
        ny = numel(act) + numel(sil);
        fig = figure('Name', ['Summary - ' lab], 'Position', [60 60 1000 + 400*twoPanel min(2400, max(420, 24*ny + 200))]);
        tl = tiledlayout(fig, 1, 1 + twoPanel, 'TileSpacing', 'compact', 'Padding', 'compact');
        title(tl, "Run-wide publishing rate per topic: " + lab, 'Interpreter', 'none')
        subtitle(tl, sprintf(['bar = run-wide average rate (log scale); %s diamond = post-warmup steady-state rate; ' ...
            'text = jitter CV; gray = silent (0 Hz)'], sty.inkName), 'Interpreter', 'none', 'FontSize', 8)
        % Rows: slowest at the bottom, fastest at the top, silent below all.
        ordAct = flipud(act(:));
        ax = nexttile(tl);
        summaryPanel(ax, sil, ordAct, cellfun(@(s) s.trueRate, S(r, ordAct)).', ...
            cellfun(@(s) s.steadyRate, S(r, ordAct)).', cellfun(@(s) s.cvPct, S(r, ordAct)).', topics, ...
            arrayfun(@(k) gcol(grp{k}), ordAct, 'UniformOutput', false), expHz, sty, true);
        xlabel(ax, 'Wall-clock rate (Hz, log scale)')
        if twoPanel
            ax2 = nexttile(tl);
            summaryPanel(ax2, sil, ordAct, cellfun(@(s) s.simRate, S(r, ordAct)).', ...
                cellfun(@(s) s.simSteadyRate, S(r, ordAct)).', cellfun(@(s) s.cvPct, S(r, ordAct)).', topics, ...
                arrayfun(@(k) gcol(grp{k}), ordAct, 'UniformOutput', false), expHz, sty, false);
            xlabel(ax2, sprintf('Simulation-time rate = rate / RTF %.3f (Hz, log scale)', rtf(r)))
            title(ax2, 'RTF-normalized (simulation time)', 'FontWeight', 'normal')
            title(ax, 'Raw (wall clock)', 'FontWeight', 'normal')
        end
        [nSaved, cnt] = saveFig(fig, saveFigures, closeFigures, sesDir, ['session_' safeName(lab) '_summary' sfx], ...
            nSaved, cnt, 'sessionSummary');
    end

    % ------------------------------- 7. session_<label>_jitter.png
    % Rate vs timing regularity. Each topic is a dot at (rate, CV); dot
    % size and colour = stall factor (longest gap / mean period).
    if want.sessionJitterMap && ~isempty(act)
        x = RATE(act, r);  y = max(CVp(act, r), 0.1);  z = STALL(act, r);
        fig = figure('Name', ['Jitter - ' lab], 'Position', [80 80 1000 640]);
        ax = axes(fig);  hold(ax, 'on')
        scatter(ax, x, y, 30 + 22 * min(z, 12), z, 'filled', 'MarkerEdgeColor', sty.ink, 'LineWidth', 0.5);
        set(ax, 'XScale', 'log', 'YScale', 'log');
        colormap(ax, seqMap);  clim(ax, [1 max(4, ceil(max(z)))]);
        cb = colorbar(ax);  cb.Label.String = sprintf('stall factor (max / mean period, %c)', 215);
        % Guides: CV 10% = steady, 50% = jittery, 100% = bursty.
        yl = [min([y; 1]) / 2, max([y; 200]) * 2];
        for g = [10 50 100; 1 2 3]
            nm = {'steady', 'jittery', 'bursty'};
            yline(ax, g(1), '--', sprintf('CV %d%% (%s)', g(1), nm{g(2)}), 'Color', sty.gray, ...
                'LabelHorizontalAlignment', 'left', 'FontSize', 8, 'HandleVisibility', 'off');
        end
        xl = [10^floor(log10(min(x) * 0.8)), 10^ceil(log10(max(x) * 1.25))];
        xlim(ax, xl);  ylim(ax, yl);
        placeLabels(ax, x, y, topics(act), xl, yl);
        hold(ax, 'off');  grid(ax, 'on');  box(ax, 'on');  logTicks(ax, 'x');  logTicks(ax, 'y')
        title(ax, "Rate vs timing jitter: " + lab, 'Interpreter', 'none')
        subtitle(ax, {'x = run-wide rate; y = CV = std dev / mean of the message period (at the final report)', ...
            'dot size and colour = stall factor: longest gap / mean period'}, 'Interpreter', 'none')
        xlabel(ax, 'Run-wide rate (Hz, log scale)');  ylabel(ax, 'Period CV (%, log scale)')
        [nSaved, cnt] = saveFig(fig, saveFigures, closeFigures, sesDir, ['session_' safeName(lab) '_jitter' sfx], ...
            nSaved, cnt, 'sessionJitterMap');
    end
end

%% ------------------------------------- 8-10. cross-run comparison figures
% Rows = selected topics active in at least one run, sorted by baseline rate
% (fastest at the top; topics without a baseline rate go to the bottom).
cmpDir = fullfile(outDir, 'comparison');
rows = find(sel & activeAny);
key = baseRaw(rows);  key(isnan(key)) = -1;
[~, o] = sortrows([key, max(RATE(rows, :), [], 2, 'omitnan')], [-1 -2]);  rows = rows(o);
nR = numel(rows);
off = ((1:nRuns) - (nRuns + 1) / 2) * min(0.2, 0.7 / max(nRuns, 1));   % per-run row offsets
figH = min(2600, max(480, 26 * nR + 220));

% ------------------------------------------- 8. compare_rates.png
% Left: Cleveland dot plot of every run's rate (log Hz). Right: % change of
% every compared run vs the baseline: filled bars = raw wall-clock, hollow
% diamonds = RTF-normalized simulation time (removes simulator slowdown).
if want.trialCompare && nR > 0
    fig = figure('Name', 'Compare rates', 'Position', [40 40 1400 figH]);
    tl = tiledlayout(fig, 1, 2, 'TileSpacing', 'compact', 'Padding', 'compact');
    title(tl, sprintf('Run-wide publishing rates across runs (baseline: %s)', baseLabel), 'Interpreter', 'none')
    st = {'left: rate per run (log scale); x at the left edge = silent (0 Hz) in that run; | = expectedHz', ...
          'right: % change vs baseline; filled = raw wall-clock'};
    if showNorm
        st{2} = [st{2} sprintf('; hollow diamond = RTF-normalized simulation time (RTF: %s)', ...
            strjoin(arrayfun(@(r) sprintf('%s %.3f', labels{r}, rtf(r)), 1:nRuns, 'UniformOutput', false), ', '))];
    end
    subtitle(tl, st, 'Interpreter', 'none', 'FontSize', 8)
    % --- left: dot plot
    ax = nexttile(tl);  hold(ax, 'on')
    V = RATE(rows, :);  pos = V(V > 0);
    xl = [10^floor(log10(min([pos; expHz(rows)]) * 0.8)), 10^ceil(log10(max([pos; expHz(rows)]) * 1.25))];
    h = gobjects(0);
    for q = 1:nR
        plot(ax, xl, [q q], ':', 'Color', [sty.gray 0.5], 'HandleVisibility', 'off');
        if ~isnan(expHz(rows(q)))
            plot(ax, expHz(rows(q)), q, '|', 'Color', sty.exp, 'MarkerSize', 14, 'LineWidth', 2, 'HandleVisibility', 'off');
        end
    end
    for r = 1:nRuns
        yq = (1:nR).' + off(r);  v = V(:, r);
        h(end+1) = plot(ax, v(v > 0), yq(v > 0), 'o', 'Color', col(r), 'MarkerFaceColor', col(r), ...
            'MarkerSize', 6, 'DisplayName', labels{r}); %#ok<SAGROW>
        plot(ax, repmat(xl(1), nnz(v == 0), 1), yq(v == 0), 'x', 'Color', col(r), 'MarkerSize', 8, ...
            'LineWidth', 1.5, 'HandleVisibility', 'off');
    end
    hold(ax, 'off');  set(ax, 'XScale', 'log', 'YDir', 'reverse');  xlim(ax, xl);  ylim(ax, [0.4 nR + 0.6])
    yticks(ax, 1:nR);  yticklabels(ax, topics(rows));  set(ax, 'TickLabelInterpreter', 'none')
    grid(ax, 'on');  box(ax, 'on');  logTicks(ax, 'x');  xlabel(ax, 'Run-wide rate (Hz, log scale)')
    legend(ax, h, 'Location', 'southoutside', 'Orientation', 'horizontal', 'Interpreter', 'none');
    % --- right: % change vs baseline
    ax2 = nexttile(tl);  hold(ax2, 'on')
    P  = (RATE(rows, :) ./ baseRaw(rows) - 1) * 100;   P(~(baseRaw(rows) > 0), :) = NaN;
    PN = (SIMR(rows, :) ./ baseSim(rows) - 1) * 100;   PN(~(baseSim(rows) > 0), :) = NaN;
    % Axis range fitted to the data (at least +/-10%), never below -100%
    % (a rate cannot fall below 0) and clipped at +300%.
    pAll = [reshape(P(:, cmpRuns), [], 1); reshape(PN(:, cmpRuns), [], 1)];
    xHi = min(300, niceCeil(max([10; 1.15 * pAll], [], 'omitnan')));
    xLo = -min(100, niceCeil(max([10; -1.15 * pAll], [], 'omitnan')));
    bh = min(0.18, 0.7 / max(numel(cmpRuns), 1));
    h = gobjects(0);
    for qq = 1:numel(cmpRuns)
        r = cmpRuns(qq);
        o2 = ((1:numel(cmpRuns)) - (numel(cmpRuns) + 1) / 2) * bh;
        yq = (1:nR).' + o2(qq);
        p = P(:, r);  ok = ~isnan(p);  pc = min(p, xHi);
        % Filled bars from 0 to the (clipped) raw % change.
        hb = patch(ax2, [zeros(1, nnz(ok)); pc(ok).'; pc(ok).'; zeros(1, nnz(ok))], ...
            [yq(ok).' - bh/2; yq(ok).' - bh/2; yq(ok).' + bh/2; yq(ok).' + bh/2], col(r), ...
            'EdgeColor', 'none', 'FaceAlpha', 0.85, 'DisplayName', [labels{r} ' (raw)']);
        if any(ok), h(end+1) = hb; end %#ok<SAGROW>
        % Values beyond the axis: arrow marker + the real number.
        big = ok & p > xHi;
        if any(big)
            plot(ax2, repmat(xHi, nnz(big), 1), yq(big), '>', 'Color', col(r), 'MarkerFaceColor', col(r), 'HandleVisibility', 'off');
            text(ax2, repmat(xHi, nnz(big), 1), yq(big), compose('%+.0f%% ', p(big)), 'FontSize', 7, ...
                'HorizontalAlignment', 'right');
        end
        if showNorm
            pn = PN(:, r);  pn(pn > xHi) = xHi;          % (min() would turn NaN into xHi)
            hd = plot(ax2, pn, yq, 'd', 'Color', sty.ink, 'MarkerFaceColor', 'none', 'MarkerSize', 6, ...
                'LineWidth', 1.1, 'DisplayName', 'RTF-normalized (sim time)');
            if qq == 1, h(end+1) = hd; else, hd.HandleVisibility = 'off'; end %#ok<SAGROW>
        end
        % n/a where there is no baseline rate or the topic has no log in this run.
        na = isnan(p);
        if any(na)
            text(ax2, zeros(nnz(na), 1), yq(na), ' n/a', 'FontSize', 7, 'Color', sty.gray);
        end
    end
    xline(ax2, 0, '-', 'Color', sty.ink, 'HandleVisibility', 'off');
    hold(ax2, 'off');  set(ax2, 'YDir', 'reverse');  xlim(ax2, [xLo xHi]);  ylim(ax2, [0.4 nR + 0.6])
    yticks(ax2, 1:nR);  yticklabels(ax2, {});  grid(ax2, 'on');  box(ax2, 'on')
    xlabel(ax2, sprintf('%% change vs %s', baseLabel), 'Interpreter', 'none')
    if ~isempty(h), legend(ax2, h, 'Location', 'southoutside', 'Orientation', 'horizontal', 'Interpreter', 'none'); end
    [nSaved, cnt] = saveFig(fig, saveFigures, closeFigures, cmpDir, ['compare_rates' sfx], nSaved, cnt, 'trialCompare');
end

% ------------------------------------ 9. compare_ratio_heatmap.png
% Rows = topics, columns = runs, colour = log2(rate / baseline rate) clipped
% to [1/4x, 4x]; the ratio is printed in each cell. A second panel shows the
% same ratio after RTF normalization whenever the runs' RTFs differ.
if want.ratioHeatmap && nR > 0
    np = 1 + heatNorm;
    fig = figure('Name', 'Ratio heatmap', 'Position', [60 60 min(1800, np * (330 + 120 * nRuns) + 120) figH]);
    tl = tiledlayout(fig, 1, np, 'TileSpacing', 'compact', 'Padding', 'compact');
    title(tl, sprintf('Rate / baseline rate (baseline: %s)', baseLabel), 'Interpreter', 'none')
    subtitle(tl, sprintf(['red = faster than baseline, blue = slower, white = same; colour clipped at %s and %s; ' ...
        'gray = no log or no baseline rate; "0 Hz" = silent'], [char(8804) char(188) char(215)], ...
        [char(8805) '4' char(215)]), 'Interpreter', 'none', 'FontSize', 8)
    for pnl = 1:np
        if pnl == 1, A = RATE(rows, :);  b = baseRaw(rows);  ttl = 'Raw wall-clock ratio';
        else,        A = SIMR(rows, :);  b = baseSim(rows);  ttl = 'RTF-normalized simulation-time ratio';
        end
        Rt = A ./ b;  Rt(~(b > 0), :) = NaN;
        % Clip with comparisons, not min/max: max(-2, NaN) would return -2
        % and paint "no baseline" cells dark blue instead of gray.
        C = log2(Rt);  C(C > 2) = 2;  C(C < -2) = -2;   % 0 Hz -> -Inf -> clipped to 1/4x
        ax = nexttile(tl);
        hi = imagesc(ax, C);  hi.AlphaData = ~isnan(C);   % NaN cells show the gray axes colour
        set(ax, 'Color', sty.gray, 'TickLabelInterpreter', 'none', 'Layer', 'top');
        colormap(ax, divMap);  clim(ax, [-2 2]);
        % Cell text: the ratio, or "0 Hz" for a topic silent in that run.
        for q = 1:nR
            for r = 1:nRuns
                if isnan(Rt(q, r)), continue, end
                if A(q, r) == 0, txt = '0 Hz'; else, txt = sprintf('%.2f%c', Rt(q, r), 215); end
                tc = [0 0 0];  if abs(C(q, r)) > 1.2, tc = [1 1 1]; end
                text(ax, r, q, txt, 'HorizontalAlignment', 'center', 'FontSize', 7 + (nR <= 20), 'Color', tc);
            end
        end
        xticks(ax, 1:nRuns);  xticklabels(ax, labels);  yticks(ax, 1:nR)
        if pnl == 1, yticklabels(ax, topics(rows)); else, yticklabels(ax, {}); end
        title(ax, ttl, 'FontWeight', 'normal')
        if pnl == np
            cb = colorbar(ax);  cb.Ticks = -2:2;
            cb.TickLabels = {[char(8804) char(188) char(215)], [char(189) char(215)], ['1' char(215)], ...
                             ['2' char(215)], [char(8805) '4' char(215)]};
            cb.Label.String = 'rate / baseline rate';
        end
    end
    [nSaved, cnt] = saveFig(fig, saveFigures, closeFigures, cmpDir, ['compare_ratio_heatmap' sfx], nSaved, cnt, 'ratioHeatmap');
end

% ----------------------------------------- 10. compare_jitter.png
% Timing quality across runs. Left: period CV (%); right: stall factor
% (longest gap / mean period) with the longest gap in ms written next to it.
if want.jitterCompare && nR > 0
    fig = figure('Name', 'Compare jitter', 'Position', [40 40 1400 figH]);
    tl = tiledlayout(fig, 1, 2, 'TileSpacing', 'compact', 'Padding', 'compact');
    title(tl, 'Timing quality across runs', 'Interpreter', 'none')
    subtitle(tl, {'left: CV = std dev / mean of the message period; right: stall factor = longest gap / mean period (text = longest gap)', ...
        'both from the final report of each capture (log scales); missing dot = silent or no log'}, ...
        'Interpreter', 'none', 'FontSize', 8)
    for pnl = 1:2
        % Floor tiny values for the log axis; NaN (silent / no log) stays NaN.
        if pnl == 1, V = CVp(rows, :);    V(V < 0.1) = 0.1;    xlab2 = 'Period CV (%, log scale)';
        else,        V = STALL(rows, :);  V(V < 1e-2) = 1e-2;  xlab2 = sprintf('Stall factor (max / mean period, %c, log scale)', 215);
        end
        ax = nexttile(tl);  hold(ax, 'on')
        pos = V(~isnan(V));
        xl = [10^floor(log10(min(pos) * 0.8)), 10^ceil(log10(max(pos) * 1.6))];
        h = gobjects(0);
        for q = 1:nR, plot(ax, xl, [q q], ':', 'Color', [sty.gray 0.5], 'HandleVisibility', 'off'); end
        if pnl == 1
            for g = [10 50 100], xline(ax, g, '--', 'Color', sty.gray, 'HandleVisibility', 'off'); end
        else
            xline(ax, 1, '--', 'Color', sty.gray, 'HandleVisibility', 'off');
        end
        for r = 1:nRuns
            yq = (1:nR).' + off(r);  v = V(:, r);  ok = ~isnan(v);
            h(end+1) = plot(ax, v(ok), yq(ok), 'o', 'Color', col(r), 'MarkerFaceColor', col(r), ...
                'MarkerSize', 6, 'DisplayName', labels{r}); %#ok<SAGROW>
            if pnl == 2
                text(ax, v(ok) * 1.08, yq(ok), compose('%.0f ms', MAXP(rows(ok), r)), 'FontSize', 6, ...
                    'Color', col(r));
            end
        end
        hold(ax, 'off');  set(ax, 'XScale', 'log', 'YDir', 'reverse');  xlim(ax, xl);  ylim(ax, [0.4 nR + 0.6])
        yticks(ax, 1:nR);  set(ax, 'TickLabelInterpreter', 'none')
        if pnl == 1, yticklabels(ax, topics(rows)); else, yticklabels(ax, {}); end
        grid(ax, 'on');  box(ax, 'on');  logTicks(ax, 'x');  xlabel(ax, xlab2)
        legend(ax, h, 'Location', 'southoutside', 'Orientation', 'horizontal', 'Interpreter', 'none');
    end
    [nSaved, cnt] = saveFig(fig, saveFigures, closeFigures, cmpDir, ['compare_jitter' sfx], nSaved, cnt, 'jitterCompare');
end

if saveFigures
    made = validPlots(cellfun(@(v) cnt.(v) > 0, validPlots));
    fprintf('\nWrote %d PNGs to %s (%s)\n', nSaved, outDir, ...
        strjoin(cellfun(@(v) sprintf('%s %d', v, cnt.(v)), made, 'UniformOutput', false), ', '));
end
if batchStartupOptionUsed, close all force, end   % lets "matlab -batch" exit

%% =================================================== local functions
function s = topicSeries(M, cap)
% One topic in one run, from its M x 6 report matrix
% [reportIdx, avgRate_hz, min_s, max_s, std_s, window].
%   satMask   report k is saturated: window >= cap, or the window stopped
%             growing (hz only prints after new messages, so a non-growing
%             window means old intervals were being dropped); once
%             saturated, every later report is too
%   tEst      estimated time since the first message. Unsaturated:
%             window / avgRate, which is exactly the sum of the intervals
%             in the buffer. Saturated: the previous tEst + the median
%             pre-saturation report spacing (1 s if there is none)
%   instRate  de-cumulated rate of the interval ending at report k:
%             (window_k - window_k-1) / (tEst_k - tEst_k-1); report 1 has
%             no predecessor, so it is avgRate(1) (a cumulative warm-up
%             value). Saturated reports: the rolling avgRate (instSat)
%   trueRate  run-wide average: final avgRate if never saturated, else the
%             mean of the saturated (rolling) avgRate values
%   steadyRate post-warmup rate (window_end - window_1) / (tEst_end - tEst_1),
%             which leaves out the start-up interval before report 1
%   driftPct  % change of the mean interval rate, second half vs first half
%   timing    period stats (ms) from the final report; cvPct = std/mean;
%             stallFactor = longest gap / mean period; isBursty = min gap
%             is 0 or under 10% of the mean period (messages in bursts)
    n = size(M, 1);
    s.avgRate = M(:, 2);  s.min_s = M(:, 3);  s.max_s = M(:, 4);  s.std_s = M(:, 5);  s.win = M(:, 6);
    w = s.win;
    sat = w >= cap;  sat(2:end) = sat(2:end) | diff(w) <= 0;
    sat = cumsum(sat) > 0;                                % saturated stays saturated
    s.satMask = sat;  s.saturated = any(sat);
    % Elapsed-time estimate.
    t = w ./ s.avgRate;                                   % valid where unsaturated (and report 1)
    un = find(~sat);
    if numel(un) >= 2, dT = median(diff(t(un))); else, dT = 1.0; end
    if ~(dT > 0), dT = 1.0; end
    for k = 2:n
        if sat(k), t(k) = t(k-1) + dT; end
    end
    s.tEst = t;
    % De-cumulated interval rates.
    r = NaN(n, 1);  r(1) = s.avgRate(1);
    for k = 2:n
        if sat(k)
            r(k) = s.avgRate(k);
        elseif t(k) > t(k-1)                              % a simulated clock reset can
            r(k) = (w(k) - w(k-1)) / (t(k) - t(k-1));     % make time run backwards: NaN
        end
    end
    s.instRate = r;  s.instSat = sat;
    % Samples for the cross-run tests: unsaturated intervals after report 1.
    iv = r(2:end);  iv = iv(~sat(2:end) & ~isnan(iv));
    s.instVals = iv;  s.instMean = mean(iv);  s.instStd = std(iv);
    if isempty(iv), s.instMean = NaN;  s.instStd = NaN; end
    % Run-wide and steady-state rates.
    if s.saturated, s.trueRate = mean(s.avgRate(sat)); else, s.trueRate = s.avgRate(end); end
    if ~s.saturated && n >= 2 && t(end) > t(1)
        s.steadyRate = (w(end) - w(1)) / (t(end) - t(1));
    else
        s.steadyRate = s.trueRate;
    end
    % Convergence: second-half vs first-half mean of the interval rates.
    v = r(2:end);  v = v(~isnan(v));  s.driftPct = NaN;
    if numel(v) >= 2
        h = floor(numel(v) / 2);  m1 = mean(v(1:h));  m2 = mean(v(h+1:end));
        if m1 > 0, s.driftPct = (m2 - m1) / m1 * 100; end
    end
    % Cumulative messages: window + 1 while exact, then extrapolated with the
    % rolling rate x time step.
    c = w + 1;
    for k = 2:n
        if sat(k), c(k) = c(k-1) + s.avgRate(k) * (t(k) - t(k-1)); end
    end
    s.cumMsgs = c;  s.nMsgs = c(end);
    % Timing quality at the final report.
    s.meanPeriod_ms = 1000 / s.trueRate;
    s.minPeriod_ms = 1000 * s.min_s(end);  s.maxPeriod_ms = 1000 * s.max_s(end);
    s.stdPeriod_ms = 1000 * s.std_s(end);
    s.cvPct = s.std_s(end) * s.trueRate * 100;
    s.stallFactor = s.max_s(end) * s.trueRate;
    s.isBursty = s.min_s(end) <= 0 || s.min_s(end) * s.trueRate < 0.1;
end

function p = welchTest(x, y)
% Two-sided Welch's t-test (unequal variances), base MATLAB only. The
% Student-t tail probability is the regularized incomplete beta function:
% p = I_{df/(df+t^2)}(df/2, 1/2), and betainc is built into MATLAB.
    nx = numel(x);  ny = numel(y);  p = NaN;
    if nx < 2 || ny < 2, return, end
    vx = var(x);  vy = var(y);  se2 = vx / nx + vy / ny;
    if se2 <= 0, if mean(x) == mean(y), p = 1; else, p = 0; end, return, end
    t = (mean(x) - mean(y)) / sqrt(se2);
    % Welch-Satterthwaite degrees of freedom.
    df = se2^2 / ((vx / nx)^2 / (nx - 1) + (vy / ny)^2 / (ny - 1));
    p = betainc(df / (df + t^2), df / 2, 0.5);
end

function p = mannWhitneyU(x, y)
% Two-sided Mann-Whitney U test, normal approximation with tie correction
% and continuity correction; base MATLAB only (erfc for the normal tail).
    x = x(:);  y = y(:);  n1 = numel(x);  n2 = numel(y);  N = n1 + n2;  p = NaN;
    if n1 < 1 || n2 < 1, return, end
    z = [x; y];
    % Average ranks for ties.
    [zs, o] = sort(z);  [~, ~, g] = unique(zs);
    avgRank = accumarray(g, (1:N).') ./ accumarray(g, 1);
    rk = zeros(N, 1);  rk(o) = avgRank(g);
    U = sum(rk(1:n1)) - n1 * (n1 + 1) / 2;  mu = n1 * n2 / 2;
    tc = accumarray(g, 1);                               % tie group sizes
    sig = sqrt(n1 * n2 / 12 * ((N + 1) - sum(tc.^3 - tc) / (N * (N - 1))));
    if sig <= 0, return, end
    zz = max(abs(U - mu) - 0.5, 0) / sig;
    p = erfc(zz / sqrt(2));
end

function h = drawRateTile(ax, s, yMax, eh, sty)
% One rate tile: de-cumulated interval bars (first / normal / saturated),
% reported cumulative average, steady-state and expected-rate lines.
% Returns the drawn layers (for a legend).
    t = s.tEst;  n = numel(t);
    x0 = [0; t(1:end-1)];  x1 = t;  r = s.instRate;
    first = false(n, 1);  first(1) = true;  ok = ~isnan(r);
    h = gobjects(0);
    hold(ax, 'on')
    p = drawBars(ax, x0(first & ~s.instSat), x1(first & ~s.instSat), r(first & ~s.instSat), sty.first, 1, sty.edge);
    if ~isempty(p), p.DisplayName = 'report 1 (cumulative)';  h(end+1) = p; end
    m = ~first & ~s.instSat & ok;
    p = drawBars(ax, x0(m), x1(m), r(m), sty.bar, 1, sty.edge);
    if ~isempty(p), p.DisplayName = 'interval rate';  h(end+1) = p; end
    m = s.instSat & ok;
    p = drawBars(ax, x0(m), x1(m), r(m), sty.sat, 0.85, sty.satEdge);
    if ~isempty(p), p.DisplayName = 'window saturated';  p.LineStyle = '--';  h(end+1) = p; end
    h(end+1) = plot(ax, t, s.avgRate, '-', 'Color', sty.avg, 'LineWidth', 2.2, 'Marker', '.', ...
        'MarkerSize', 12, 'DisplayName', 'cumulative average');
    h(end+1) = yline(ax, s.steadyRate, '--', 'Color', sty.life, 'LineWidth', 1.1, 'DisplayName', 'steady state');
    if ~isnan(eh)
        h(end+1) = yline(ax, eh, ':', 'Color', sty.exp, 'LineWidth', 1.6, 'DisplayName', 'expectedHz');
    end
    hold(ax, 'off')
    xlim(ax, [0 max(t(end), 1)]);  ylim(ax, [0 yMax]);  box(ax, 'on');  grid(ax, 'on')
end

function silentTile(ax, lab, sty)
% Placeholder tile for a run in which the topic was logged but silent.
    text(ax, 0.5, 0.5, 'Silent (0 messages)', 'Units', 'normalized', 'HorizontalAlignment', 'center', ...
        'FontSize', 11, 'Color', sty.gray);
    set(ax, 'XTick', [], 'YTick', []);  box(ax, 'on')
    title(ax, lab, 'Interpreter', 'none')
end

function shadeSat(ax, t, sat, yTop, sty)
% Light amber background behind the saturated part of a capture.
    k1 = find(sat, 1);
    if isempty(k1), return, end
    xa = 0;  if k1 > 1, xa = t(k1 - 1); end
    patch(ax, [xa t(end) t(end) xa], [0 0 yTop yTop], sty.sat, 'EdgeColor', 'none', 'FaceAlpha', 0.15, ...
        'HandleVisibility', 'off');
end

function y = rateAxisMax(S, eh)
% Shared y limit for rate tiles: the tallest bar or average line, but at
% most 2.5x the largest cumulative average (a single tiny-interval spike
% would otherwise squash every other bar), rounded up to a nice number.
    top = 0;  cap = 0;
    for i = 1:numel(S)
        if isempty(S{i}), continue, end
        s = S{i};
        top = max([top; s.instRate(~isnan(s.instRate)); s.avgRate; s.steadyRate]);
        cap = max([cap; s.avgRate]);
    end
    if ~isnan(eh), top = max(top, eh);  cap = max(cap, eh); end
    y = niceCeil(1.08 * max(min(top, 2.5 * cap), 1e-3));
end

function y = niceCeil(v)
% Round v up to 1, 2, 2.5 or 5 x a power of ten.
    if ~(v > 0), y = 1; return, end
    e = 10^floor(log10(v));  m = v / e;
    steps = [1 2 2.5 5 10];
    y = steps(find(steps >= m - 1e-9, 1)) * e;
end

function p = drawBars(ax, x0, x1, h, color, alpha, edgeColor)
% One patch per interval [x0, x1] x [0, h]: area = rate * dt = messages.
% Returns the patch (for a legend) or [] if there was nothing to draw.
    p = [];
    if nargin < 7, edgeColor = 'none'; end
    if isempty(x0), return, end
    % Each column of the X/Y matrices is one rectangle's 4 corners
    % (bottom-left, bottom-right, top-right, top-left).
    p = patch(ax, [x0 x1 x1 x0].', [0*h 0*h h h].', color, 'EdgeColor', edgeColor, ...
        'LineWidth', 0.75, 'FaceAlpha', alpha);
end

function h = drawBand(ax, x, lo, hi, ok, color, alpha)
% Shaded band between lo and hi, broken where ok is false. Returns the first
% patch (for the legend) or [] if nothing was drawn.
    % Runs of consecutive true values in ok: s0 = start, s1 = end index.
    h = [];  d = diff([false; ok(:); false]);  s0 = find(d == 1);  s1 = find(d == -1) - 1;
    for j = 1:numel(s0)
        i = (s0(j):s1(j)).';
        % Polygon: along the lower edge forward, back along the upper edge.
        p = patch(ax, [x(i); flipud(x(i))], [lo(i); flipud(hi(i))], color, ...
            'EdgeColor', 'none', 'FaceAlpha', alpha);
        if isempty(h), h = p; else, p.HandleVisibility = 'off'; end
    end
end

function hbarShare(ax, vals, names, colors, total, sty)
% Horizontal bars sorted ascending (largest on top), each labelled with
% "<msgs/s> (<% of total>)".
    [vals, o] = sort(vals(:));  names = names(o);  colors = colors(o, :);
    n = numel(vals);  hold(ax, 'on')
    for i = 1:n
        barh(ax, i, vals(i), 0.75, 'FaceColor', colors(i, :), 'EdgeColor', sty.edge);
    end
    xm = max(max(vals), eps) * 1.45;
    text(ax, vals + xm * 0.01, (1:n).', compose('%.1f (%.1f%%)', vals, 100 * vals / max(total, eps)), ...
        'FontSize', 7 + (n <= 25));
    hold(ax, 'off');  xlim(ax, [0 xm]);  ylim(ax, [0.4 n + 0.6]);  grid(ax, 'on');  box(ax, 'on')
    yticks(ax, 1:n);  yticklabels(ax, names);  set(ax, 'TickLabelInterpreter', 'none')
    if n > 25, ax.FontSize = 7; end
end

function summaryPanel(ax, sil, act, v, vs, cv, topics, colors, expHz, sty, showCv)
% Log-scale horizontal bars from the axis minimum to each rate v (act rows,
% slowest first) with a steady-state diamond vs and a CV label; silent
% topics (sil) are listed below in gray at the axis minimum.
    ns = numel(sil);  na = numel(act);  hold(ax, 'on')
    pos = [v(v > 0); vs(vs > 0)];  if isempty(pos), pos = 1; end
    xl = [10^floor(log10(min(pos) * 0.8)), 10^ceil(log10(max(pos) * 1.6))];
    for i = 1:na
        y = ns + i;
        patch(ax, [xl(1) v(i) v(i) xl(1)], [y-0.35 y-0.35 y+0.35 y+0.35], colors{i}, 'EdgeColor', sty.edge);
        plot(ax, vs(i), y, 'd', 'Color', sty.ink, 'MarkerFaceColor', sty.ink, 'MarkerSize', 5);
        if ~isnan(expHz(act(i))), plot(ax, expHz(act(i)), y, '|', 'Color', sty.exp, 'MarkerSize', 12, 'LineWidth', 2); end
        lbl = sprintf(' %.4g Hz', v(i));                  % 4 significant digits: 1765, 370.5, 7.468
        if showCv, lbl = sprintf('%s, CV %.0f%%', lbl, cv(i)); end
        text(ax, max(v(i), vs(i)) * 1.05, y, lbl, 'FontSize', 7);
    end
    for i = 1:ns
        text(ax, xl(1), i, '  silent (0 Hz)', 'FontSize', 7, 'Color', sty.gray);
    end
    hold(ax, 'off');  set(ax, 'XScale', 'log');  xlim(ax, xl);  ylim(ax, [0.4 ns + na + 0.6])
    yticks(ax, 1:ns + na);  yticklabels(ax, [topics(sil(:)); topics(act(:))]);
    set(ax, 'TickLabelInterpreter', 'none');  grid(ax, 'on');  box(ax, 'on');  logTicks(ax, 'x')
    if ns + na > 30, ax.FontSize = 7; end
    % Gray tick labels for the silent rows.
    tl = ax.YTickLabel;
    for i = 1:ns, tl{i} = ['\color[rgb]{0.5,0.5,0.5}' strrep(strrep(tl{i}, '\', '\\'), '_', '\_')]; end
    if ns, ax.TickLabelInterpreter = 'tex';
        for i = ns + 1:ns + na, tl{i} = strrep(strrep(tl{i}, '\', '\\'), '_', '\_'); end
        ax.YTickLabel = tl;
    end
end

function placeLabels(ax, x, y, names, xl, yl)
% Topic labels next to scatter points, nudged upward until they do not
% overlap an already placed label (greedy, in normalized log coordinates).
    nx = (log10(x) - log10(xl(1))) / diff(log10(xl));
    ny = (log10(y) - log10(yl(1))) / diff(log10(yl));
    [~, o] = sort(ny);  placed = zeros(0, 2);
    for i = o(:).'
        px = nx(i) + 0.012;  py = ny(i);
        for it = 1:30
            if isempty(placed) || ~any(abs(placed(:,1) - px) < 0.16 & abs(placed(:,2) - py) < 0.03), break, end
            py = py + 0.03;
        end
        placed(end+1, :) = [px py]; %#ok<AGROW>
        X = 10^(log10(xl(1)) + px * diff(log10(xl)));  Y = 10^(log10(yl(1)) + py * diff(log10(yl)));
        if abs(py - ny(i)) > 0.02, plot(ax, [x(i) X], [y(i) Y], '-', 'Color', [0.5 0.5 0.5], 'LineWidth', 0.5); end
        text(ax, X, Y, names{i}, 'FontSize', 7, 'Interpreter', 'none', 'VerticalAlignment', 'middle');
    end
end

function logTicks(ax, which)
% Plain-number tick labels (0.1, 1, 10, 100, ...) on a log axis.
    lim = ax.([upper(which) 'Lim']);
    tk = 10.^(floor(log10(lim(1))):ceil(log10(lim(2))));
    tk = tk(tk >= lim(1) * 0.999 & tk <= lim(2) * 1.001);
    ax.([upper(which) 'Tick']) = tk;
    ax.([upper(which) 'TickLabel']) = compose('%g', tk);
end

function g = assignGroups(topics, G)
% Subsystem group per topic: an exact (case-insensitive) match in column 1
% of G wins; otherwise the first row whose text is contained in the topic.
    g = repmat({'Other'}, numel(topics), 1);
    for i = 1:numel(topics)
        k = find(strcmpi(G(:, 1), topics{i}), 1);
        if isempty(k), k = find(cellfun(@(p) contains(topics{i}, p, 'IgnoreCase', true), G(:, 1)), 1); end
        if ~isempty(k), g{i} = G{k, 2}; end
    end
end

function c = pickColor(g, gcol, restColor)
% Colour of a group bar; the merged "rest" bar is gray.
    if strcmp(g, 'rest of ROS2 topics'), c = restColor; else, c = gcol(g); end
end

function v = expectedRates(E, topics)
% Expected rate per topic (NaN = none) from a {topic, Hz} cell or a struct
% keyed by the topic's file-safe name (e.g. imu_data_raw).
    v = NaN(numel(topics), 1);
    if isstruct(E)
        for f = fieldnames(E).'
            m = strcmpi(cellfun(@topicSafe, topics, 'UniformOutput', false), f{1});
            v(m) = E.(f{1});
        end
    elseif iscell(E) && ~isempty(E)
        if size(E, 2) ~= 2, E = reshape(E, 2, []).'; end    % flat {t1, hz1, t2, hz2}
        for i = 1:size(E, 1)
            v(strcmpi(topics, E{i, 1})) = E{i, 2};
        end
    end
end

function b = resolveBaseline(bl, labels, condition)
% baselineRun -> run index; 0 = expectedHz. Text is matched against the run
% labels first, then against the runs' condition from read_hz_logs.py (so
% 'stationary' also finds a run labelled e.g. robot_fixed); no match at all
% falls back to run 1 with a note.
    if ischar(bl) || isstring(bl)
        bl = char(bl);
        if strcmpi(bl, 'expected'), b = 0; return, end
        b = find(contains(labels, bl, 'IgnoreCase', true), 1);
        if isempty(b), b = find(strcmpi(condition, bl), 1); end
        if isempty(b)
            fprintf('note: baselineRun ''%s'' matches no run label or condition; using run 1 (%s)\n', bl, labels{1});
            b = 1;
        end
    else
        if bl < 1 || bl > numel(labels) || bl ~= round(bl)
            error('plotRos2Hz:baseline', 'baselineRun = %g but the .mat has %d run(s).', bl, numel(labels));
        end
        b = bl;
    end
end

function s = fmtNum(v, f)
% Number -> text for the tables; NaN / Inf -> '-'.
    if isempty(v) || ~isfinite(v), s = '-'; else, s = sprintf(f, v); end
end

function printTable(hdr, C, leftCols)
% Print a header + rows table with aligned columns (leftCols left-aligned,
% the rest right-aligned).
    w = cellfun(@numel, [hdr; C]);  w = max(w, [], 1);
    line = @(row) strjoin(arrayfun(@(k) padCell(row{k}, w(k), ismember(k, leftCols)), ...
        1:numel(row), 'UniformOutput', false), '  ');
    fprintf('  %s\n', line(hdr));
    for i = 1:size(C, 1), fprintf('  %s\n', line(C(i, :))); end
end

function s = padCell(s, w, left)
% Pad text to width w, left- or right-aligned.
    if left, s = [s repmat(' ', 1, w - numel(s))]; else, s = [repmat(' ', 1, w - numel(s)) s]; end
end

function writeCsv(fid, ttl, hdr, C)
% One CSV section: a title line, the header, then the rows. Fields with a
% comma or quote are quoted.
    q = @(s) csvField(s);
    fprintf(fid, '%s\n', q(ttl));
    fprintf(fid, '%s\n', strjoin(cellfun(q, hdr, 'UniformOutput', false), ','));
    for i = 1:size(C, 1)
        fprintf(fid, '%s\n', strjoin(cellfun(q, C(i, :), 'UniformOutput', false), ','));
    end
end

function s = csvField(s)
% Quote a CSV field if it contains a comma, quote or newline.
    if any(s == ',' | s == '"' | s == newline), s = ['"' strrep(s, '"', '""') '"']; end
end

function n = safeName(s)
% Make a string safe for file/folder names: anything other than letters,
% digits, _, - and . becomes _.
    n = regexprep(s, '[^\w\-.]', '_');
end

function n = topicSafe(t)
% Folder / file name of a topic: '/camera/image_raw' -> 'camera_image_raw'.
    n = regexprep(safeName(t), '^_+', '');
    if isempty(n), n = 'topic'; end
end

function [nSaved, cnt] = saveFig(fig, doSave, doClose, outDir, name, nSaved, cnt, key)
% Write fig to outDir\name.png at 200 dpi (creating the folder if needed),
% count it under its plot key, and optionally close it.
    if doSave
        if ~isfolder(outDir), mkdir(outDir); end
        exportgraphics(fig, fullfile(outDir, [name '.png']), 'Resolution', 200);
        nSaved = nSaved + 1;  cnt.(key) = cnt.(key) + 1;
    end
    if doClose, close(fig); end
end
