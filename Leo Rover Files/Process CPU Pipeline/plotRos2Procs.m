% plotRos2Procs.m - CPU plots for the ROS2 nodes in Leo Rover ps logs.
%
% Plotting only. read_proc_csv.py turns the proc_*.csv logs into a .mat
% (Workspace\<exp>.mat); this script reads it and writes PNGs to
% Plots\<exp>\<node>\ (per-node figures) and Plots\<exp>\session_<label>\
% (per-run figures). Step-by-step instructions: README.txt. All relative
% paths resolve against this script's own folder (Leo Rover Files\Process CPU
% Pipeline\), so it works from any MATLAB current folder.
%
% Overview of the script:
%   PLOTS / SETTINGS   - the only part you normally edit
%   what to make       - checks plotsToMake and turns it into on/off flags
%   load               - reads the .mat written by read_proc_csv.py
%   compute            - per run and node: cumulative CPU, rates, refinement
%   style              - colours, theme detection, shared labels
%   1-6                - one block per plot type
%   local functions    - the maths (nodeSeries, refineCpu, refinedRates)
%                        and small drawing/saving helpers
%
% Terms used below:
%   run        = one CSV log (one rover session)
%   collection = one ps snapshot in a run (index dc = 1, 2, ...)
%   sighting   = a collection in which a given PID/node appears
%   TIME       = ps cumulative CPU seconds (whole seconds)
%   %CPU       = ps lifetime-average CPU = 100 * CPU time / process age

% ---------------------------------------------------------------- PLOTS
% Which plots to make in this run. Delete or %-out a line to skip it;
% {'all'} makes every plot. Not case-sensitive. See README.txt,
% "READING THE PLOTS", for how to interpret each one.
plotsToMake = { ...
    'nodeStair'     % <node>_stair.png: cumulative CPU since first seen,
                    %   one line per run; slope = CPU load
    'nodeRate'      % <node>_rate.png: CPU s per s between snapshots, a tile
                    %   per run; bars = TIME, lines = refined from %CPU,
                    %   dashed = lifetime average
    'sessionStair'  % session_<label>_stair.png: nodeStair with all nodes
                    %   on one axes, one figure per run
    'sessionRate'   % session_<label>_rate.png: nodeRate layers, one tile
                    %   per node, sorted by total CPU
    'capacity'      % session_<label>_capacity.png: % of rover CPU (all
                    %   cores = 100%), stacked by node, + session means
    'ratio'         % session_<label>_ratio.png: heatmap of current rate /
                    %   lifetime average; red = busier, blue = quieter
    };

% ------------------------------------------------------------- SETTINGS
matFile     = fullfile('Workspace', '20260812_133251.mat');  % from read_proc_csv.py
outDir      = '';           % '' = Plots\<matFile name>; one subfolder per node
                            % and one per session (run) inside it
saveFigures = true;         % write PNGs (200 dpi); nothing else is saved
nCores      = struct('pi', 4, 'jetson', 6);  % all cores = 100% on the capacity plot.
                            % Pi: 4. Jetson: 6 assumes an Orin Nano (its log shows
                            % CPUs 0-5 and cpufreq policies 0 and 4) - check the model.
smoothWin_s = 15;           % moving-average window for the refined rate (s)
pcpuQuant   = 'floor';      % how ps cuts %CPU to 0.1: procps uses integer maths, so
                            % 'floor' (true value in [p, p+0.1)); 'round' = [p-0.05, p+0.05)
stampRes_s  = 1;            % resolution of the logger's timestamps (s); widens the
                            % age used by the refinement by this much either way
nodeFilter  = {};           % {} = all nodes; {'micro_ros_agent'} = that node only;
                            % case-insensitive substring match, e.g. {'heading'}

%% ----------------------------------------------------------- what to make
% Normalise plotsToMake to a lowercase column of names.
validPlots = {'nodeStair','nodeRate','sessionStair','sessionRate','capacity','ratio'};
req = lower(cellstr(string(plotsToMake(:))));
if isempty(req)
    error('plotRos2Procs:nothingToPlot', 'plotsToMake is empty: nothing to plot.');
end
% 'all' expands to every valid plot name.
if any(strcmp(req, 'all')), req = lower(validPlots(:)); end
% Catch typos: anything requested that isn't a known plot name is an error.
bad = setdiff(req, lower(validPlots));
if ~isempty(bad)
    error('plotRos2Procs:unknownPlot', 'Unknown plot name(s): %s.\nValid names: %s, or ''all''.', ...
        strjoin(bad, ', '), strjoin(validPlots, ', '));
end
% want.<plotName> = true/false for each plot, used by the "if want.X" blocks.
for v = validPlots, want.(v{1}) = ismember(lower(v{1}), req); end
% The %CPU refinement is only needed by the rate-based plots (not the stairs),
% so it is skipped when only stair plots are requested.
needRefine = want.nodeRate || want.sessionRate || want.capacity || want.ratio;
% qz describes how ps quantises %CPU: the true value lies in
% [pcpu - dLo, pcpu + dHi). Used by refineCpu.
switch lower(char(pcpuQuant))       % true %CPU in [pcpu - dLo, pcpu + dHi)
    case 'floor', qz = struct('dLo', 0,    'dHi', 0.1);
    case 'round', qz = struct('dLo', 0.05, 'dHi', 0.05);
    otherwise, error('plotRos2Procs:pcpuQuant', 'pcpuQuant must be ''floor'' or ''round''.');
end
% Timestamp resolution also goes into qz so refineCpu gets everything in one struct.
qz.ts = stampRes_s;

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
if isempty(outDir), outDir = fullfile(here, 'Plots', expName); end

% Load the variables written by read_proc_csv.py and convert the cell
% arrays to column cellstr / cell so they index the same way everywhere.
M0 = load(matFile);
labels = cellstr(M0.labels(:));  device = cellstr(M0.device(:));
nodes  = cellstr(M0.nodes(:));   nNodes = numel(nodes);
data   = M0.data(:);             other  = M0.other(:);
nRuns  = numel(labels);
% ncoll = number of real (non-padding) collections per run. Older .mat files
% lack it, so count the nonzero entries of the zero-padded timedata instead.
if isfield(M0, 'ncoll'), ncoll = M0.ncoll(:); else, ncoll = sum(M0.timedata > 0, 2); end

% node selection
% sel(i) = true if node i should be plotted. sfx is a filename suffix that
% marks session figures made from a subset of nodes.
if isempty(nodeFilter)
    sel = true(nNodes, 1);  sfx = '';
else
    nodeFilter = cellstr(nodeFilter);  sel = false(nNodes, 1);
    % Each filter entry selects every node whose name contains it.
    for f = nodeFilter(:).'
        m = contains(nodes, f{1}, 'IgnoreCase', true);
        % A filter that matches nothing is probably a typo: stop and list
        % the available node names.
        if ~any(m)
            error('plotRos2Procs:noNode', 'nodeFilter ''%s'' matches no node. Available nodes:\n  %s', ...
                f{1}, strjoin(nodes, '\n  '));
        end
        sel = sel | m;
    end
    % One node selected -> suffix is its name; several -> '_selected'.
    if nnz(sel) == 1, sfx = ['_' safeName(nodes{sel})]; else, sfx = '_selected'; end
    fprintf('nodeFilter selected %d node(s): %s\n', nnz(sel), strjoin(nodes(sel), ', '));
end
% Row vector of selected node indices (row so "for idx = selIdx" loops over them).
selIdx = find(sel).';
fprintf('Plots: %s\n', strjoin(validPlots(cellfun(@(v) want.(v), validPlots)), ', '));

%% ------------------------------------------------------------- compute
% Results are stored per (run, node) so every plot below can reuse them.
ser = cell(nRuns, nNodes);    % nodeSeries (+ refined fields) per run, node
oth = cell(nRuns, 1);         % 'other, visible' smoothed rate per run
E   = cell(nRuns, 1);         % elapsed time of each collection (s)
for r = 1:nRuns
    % Collection times of this run (dropping the zero padding), shifted so
    % the first collection is at 0 s. e is a short alias for E{r}.
    t = M0.timedata(r, 1:ncoll(r));  E{r} = t(:) - t(1);  e = E{r};
    % D = this run's ROS rows: [dc, cpu_s, pid, nodeIdx, pcpu, rss_kb].
    D = data{r};
    % Nodes that appear in this run.
    inRun = unique(D(:,4)).';
    % Nodes to compute: the selected ones, or all of them if the capacity
    % plot is wanted (it shows unselected nodes as "rest of ROS2").
    todo  = inRun(sel(inRun) | want.capacity);    % capacity needs every node
    fprintf('\n%s: %d collections over %.0f s, %d nodes\n', labels{r}, numel(e), e(end), numel(inRun));
    % Counters for the refinement summary line printed after the node loop.
    nClipAll = 0;  nSightAll = 0;  nFbAll = 0;  nPidAll = 0;
    for idx = todo
        % TIME-based series for this node: cumulative CPU, interval rates,
        % lifetime average (see nodeSeries at the bottom).
        s = nodeSeries(D, e, idx);
        if needRefine
            % Sharper rates that combine TIME with %CPU (see refineCpu /
            % refinedRates): thin = per interval, sm = moving average,
            % smErr = its +/- band, refTotal = refined total CPU.
            [s.thin, s.sm, s.smErr, s.refTotal, info] = refinedRates(s.P, e, smoothWin_s, qz);
            % Print one diagnostic line per PID (char 177 = the +/- sign).
            for q = 1:numel(info)
                fprintf('  refine %-26s PID %6d: age %6.1f %c %5.1f s; %2d/%2d sightings tightened by TIME / monotonicity', ...
                    nodes{idx}, info(q).pid, info(q).a, 177, info(q).da, info(q).nClip, info(q).n);
                % "TIME-based" = refinement failed for this PID and its rate
                % falls back to the plain TIME estimate; say why.
                if info(q).fallback, fprintf('; TIME-based (%s)', info(q).reason); end
                fprintf('\n');
                nClipAll = nClipAll + info(q).nClip;  nSightAll = nSightAll + info(q).n;
                nFbAll = nFbAll + info(q).fallback;   nPidAll = nPidAll + 1;
            end
        end
        ser{r, idx} = s;
    end
    if needRefine
        fprintf(['  refinement (%%CPU %s): %d of %d sightings tightened by TIME or monotonicity; ' ...
                 '%d of %d PIDs TIME-based\n'], lower(char(pcpuQuant)), nClipAll, nSightAll, nFbAll, nPidAll);
    end
    % Capacity plot also needs the non-ROS processes that the logger saw
    % ("other, visible"): refine them the same way, as one combined series.
    if want.capacity
        O = other{r};
        % Guarantee a 0x4 matrix even if the run had no non-ROS rows.
        if isempty(O), O = zeros(0, 4); end
        % O is already [dc cpu pid pcpu]: split it by PID and refine all of
        % them together (one summed series for "other").
        [~, smO, ~, ~, infoO] = refinedRates(pidList(O), e, smoothWin_s, qz);
        smO(isnan(smO)) = 0;                % not in the top 40 = not counted
        oth{r} = smO;
        fprintf('  other, visible: %d non-ROS PIDs, %d TIME-based\n', numel(infoO), ...
            nnz([infoO.fallback]));
    end
    % session summary (TIME-based)
    % Per node: number of PIDs, total TIME, and average share of the whole
    % rover (TIME / session length / number of cores).
    dT = e(end) - e(1);  nc = nCores.(device{r});
    fprintf('  %-26s %5s %8s %10s\n', 'node', 'PIDs', 'TIME (s)', '% of rover');
    for idx = todo
        s = ser{r, idx};
        fprintf('  %-26s %5d %8.0f %9.2f%%\n', nodes{idx}, s.nP, s.total, s.total / dT / nc * 100);
    end
end

%% ----------------------------------------------------------- style
% Line colours for runs / nodes (RGB 0-255, scaled to 0-1 below).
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
% If there are more runs/nodes than colours, extend with MATLAB's lines().
nNeed = max(nRuns, nNodes);
if nNeed > size(clist, 1), clist = [clist; lines(nNeed - size(clist, 1))]; end
% col(i) = colour number i, wrapping around the list.
col = @(i) clist(mod(i-1, size(clist, 1)) + 1, :);
% Fixed colours for the rate tiles: bar = full TIME bar, partial = only some
% PIDs bracket the interval, gray = unobserved, edge = bar outline,
% refined = %CPU-refined lines, ink = black/white depending on the theme.
sty.bar     = [0.00 0.45 0.74];  sty.partial = [0.55 0.75 0.90];
sty.gray    = [0.5 0.5 0.5];     sty.edge    = [0.00 0.25 0.45];
sty.refined = [0.85 0.33 0.10];  sty.ink     = [0 0 0];  sty.inkName = 'black';
if isDark, sty.ink = [1 1 1];  sty.inkName = 'white'; end    % lines that must contrast
sty.life = 0.15 + 0.7 * sty.ink;                              % with the background
% Shared subtitle for the rate figures (char 177 = +/-).
rateSub = {'bar area = recorded CPU; TIME bars quantized to 1 s; light = some PIDs bracketed; gray = unobserved', ...
           sprintf('lines = rate refined from %%CPU (%cband); thick = %g s moving average', 177, smoothWin_s), ...
           'dashed = lifetime average (ps %CPU)'};
xlab = "Elapsed time since log start (s)";
% Count of PNGs written, reported at the end.
nSaved = 0;

%% --------------------------------------------- 1. <node>_stair.png
% One figure per selected node: its cumulative CPU over time, one stair line
% per run, so runs can be compared directly.
if want.nodeStair
    for idx = selIdx
        % Runs in which this node was computed (non-empty cells).
        rr = find(~cellfun(@isempty, ser(:, idx))).';
        if isempty(rr), continue, end
        fig = figure('Name', ['Cumulative CPU - ' nodes{idx}]);
        ax = axes(fig);  hold(ax, 'on')
        for r = rr
            s = ser{r, idx};
            % x = elapsed time of each sighting, y = CPU since first sighting.
            % stairs holds the value flat until the next sighting.
            stairs(ax, E{r}(s.dc), s.cum, 'Color', col(r), 'LineWidth', 1.2, 'Marker', '.', ...
                'MarkerSize', 8, 'DisplayName', labels{r});
        end
        hold(ax, 'off');  grid(ax, 'on')
        title(ax, "CPU accumulated since each PID's first sighting: " + nodes{idx}, 'Interpreter', 'none')
        % Subtitle notes whether the node ran as one PID or several (e.g.
        % restarted), in which case the PIDs' curves are summed.
        nP = cellfun(@(s) s.nP, ser(rr, idx));
        if max(nP) == 1, note = 'one PID per run'; else, note = sprintf('%d-%d PIDs per run, summed', min(nP), max(nP)); end
        subtitle(ax, [note '; dots = sightings, held flat between them; lines end at last sighting'], ...
            'Interpreter', 'none')
        xlabel(ax, xlab);  ylabel(ax, "CPU time since first sighting (s)")
        legend(ax, 'show', 'Location', 'southeast', 'Interpreter', 'none');
        % Saved to Plots\<exp>\<node>\<node>_stair.png
        if saveFigures, savePng(fig, fullfile(outDir, safeName(nodes{idx})), [safeName(nodes{idx}) '_stair']); nSaved = nSaved + 1; end
    end
end

%% ---------------------------------------------- 2. <node>_rate.png
% One figure per selected node, one tile per run: CPU rate (CPU s per s)
% between sightings, with TIME bars and the refined %CPU lines on top.
if want.nodeRate
    for idx = selIdx
        rr = find(~cellfun(@isempty, ser(:, idx))).';
        if isempty(rr), continue, end
        % Same y limit on every tile so runs are comparable.
        yMax = rateAxisMax(ser(rr, idx));
        % Up to 4 tiles per row; the figure grows with the number of tiles.
        nc = min(4, numel(rr));
        fig = figure('Name', ['CPU rate - ' nodes{idx}], 'Position', [100 100 780 + 340*(nc-1) 480 + 260*(ceil(numel(rr)/nc)-1)]);
        tl = tiledlayout(fig, ceil(numel(rr)/nc), nc, 'TileSpacing', 'compact', 'Padding', 'compact');
        title(tl, "Interval-average CPU rate between sightings: " + nodes{idx}, 'Interpreter', 'none')
        subtitle(tl, rateSub, 'Interpreter', 'none')
        xlabel(tl, xlab);  ylabel(tl, "CPU s per elapsed s")
        for r = rr
            ax = nexttile(tl);
            % Bars, refined lines, band and lifetime average (see drawRateTile).
            drawRateTile(ax, E{r}, ser{r, idx}, yMax, sty);
            title(ax, labels{r}, 'Interpreter', 'none')
        end
        if saveFigures, savePng(fig, fullfile(outDir, safeName(nodes{idx})), [safeName(nodes{idx}) '_rate']); nSaved = nSaved + 1; end
    end
end

%% ------------------------------------------ 3-6. per-run session figures
% Plots 3-6 show all (selected) nodes of ONE run together; one set per run.
for r = 1:nRuns
    e = E{r};  nc = nCores.(device{r});  lab = labels{r};
    has = find(~cellfun(@isempty, ser(r, :)));            % nodes computed in this run
    shown = has(sel(has));
    if isempty(shown), continue, end
    % Order nodes by total CPU (largest first) for legends and tiles.
    [~, o] = sort(cellfun(@(s) s.total, ser(r, shown)), 'descend');  shown = shown(o);
    % Midpoint of each interval between collections (x for interval values).
    mid = (e(1:end-1) + e(2:end)) / 2;
    sesDir = fullfile(outDir, ['session_' lab]);           % this run's session figures

    % ------------------------------------- 3. session_<label>_stair.png
    % Like plot 1, but every node of this run on one axes.
    if want.sessionStair
        fig = figure('Name', ['Cumulative CPU - ' lab], 'Position', [100 100 1000 520]);
        ax = axes(fig);  hold(ax, 'on')
        for j = 1:numel(shown)
            s = ser{r, shown(j)};
            stairs(ax, e(s.dc), s.cum, 'Color', col(j), 'LineWidth', 1.2, 'Marker', '.', ...
                'MarkerSize', 8, 'DisplayName', nodes{shown(j)});
        end
        hold(ax, 'off');  grid(ax, 'on')
        title(ax, "CPU accumulated since each PID's first sighting: " + lab, 'Interpreter', 'none')
        subtitle(ax, sprintf('%d nodes, PIDs summed per node; dots = sightings, held flat between them', ...
            numel(shown)), 'Interpreter', 'none')
        xlabel(ax, xlab);  ylabel(ax, "CPU time since first sighting (s)")
        % Legend outside the axes: there can be many nodes.
        legend(ax, 'show', 'Location', 'eastoutside', 'Interpreter', 'none');
        if saveFigures, savePng(fig, sesDir, ['session_' lab '_stair' sfx]); nSaved = nSaved + 1; end
    end

    % -------------------------------------- 4. session_<label>_rate.png
    % Like plot 2, but one tile per node of this run (sorted by total CPU).
    if want.sessionRate
        % Shared y limit across all node tiles.
        yMax = rateAxisMax(ser(r, shown));
        % Grid of up to 4 columns; height capped at 880 px.
        nt = numel(shown);  ncol = min(4, nt);  nrow = ceil(nt / ncol);
        fig = figure('Name', ['CPU rate - ' lab], 'Position', [60 60 330*ncol + 200 min(880, 190*nrow + 150)]);
        tl = tiledlayout(fig, nrow, ncol, 'TileSpacing', 'compact', 'Padding', 'compact');
        title(tl, "Interval-average CPU rate between sightings: " + lab, 'Interpreter', 'none')
        subtitle(tl, [rateSub(1:2), {[rateSub{3} '; tiles sorted by total CPU (TIME s in brackets)']}], ...
            'Interpreter', 'none')
        xlabel(tl, xlab);  ylabel(tl, "CPU s per elapsed s")
        for j = 1:nt
            ax = nexttile(tl);
            drawRateTile(ax, e, ser{r, shown(j)}, yMax, sty);
            % Tile title: node name and its total TIME in seconds.
            title(ax, sprintf('%s (%g s)', nodes{shown(j)}, ser{r, shown(j)}.total), 'Interpreter', 'none')
        end
        if saveFigures, savePng(fig, sesDir, ['session_' lab '_rate' sfx]); nSaved = nSaved + 1; end
    end

    % ---------------------------------- 5. session_<label>_capacity.png
    % Left (3/4 width): stacked area of each node's smoothed rate as % of the
    % whole rover CPU (all cores = 100%), plus non-ROS processes in gray.
    % Right (1/4 width): horizontal bars of each node's session mean.
    if want.capacity
        dT = e(end) - e(1);
        % Smoothed refined rate of every computed node, one column per node,
        % converted to % of rover: rate (cores busy) * 100 / number of cores.
        smAll = cell2mat(cellfun(@(s) s.sm, ser(r, has), 'UniformOutput', false)) * 100 / nc;
        rosTot = sum(smAll, 2);                         % NaN where any node is unobserved
        % Helpers that sum, over a set of node indices ii: total TIME (tSec),
        % number of PIDs (tPid, = +/- error in s since TIME is cut to 1 s),
        % and refined total CPU (tRef).
        tSec = @(ii) sum(cellfun(@(s) s.total, ser(r, ii)));
        tPid = @(ii) sum(cellfun(@(s) s.nP,    ser(r, ii)));
        tRef = @(ii) sum(cellfun(@(s) s.refTotal, ser(r, ii)));
        % Build the stack layers, their names, colours and, for the bar
        % chart, which node indices each layer covers (barIdx).
        if isempty(sfx)                                 % every node in colour
            [~, o] = ismember(shown, has);  layers = smAll(:, o);
            names = nodes(shown);  colors = cell2mat(arrayfun(col, (1:numel(shown)).', 'UniformOutput', false));
            barIdx = num2cell(shown);
        else                                            % rest of ROS2 (gray) under the selection
            % Unselected nodes are lumped into one gray "rest of ROS2" layer
            % at the bottom; the selected nodes are stacked on top in colour.
            rest = setdiff(has, shown);
            [~, o] = ismember(shown, has);
            layers = [sum(smAll(:, ismember(has, rest)), 2), smAll(:, o)];
            names  = [{'rest of ROS2'}; nodes(shown(:))];
            colors = [0.55 0.55 0.55; cell2mat(arrayfun(col, (1:numel(shown)).', 'UniformOutput', false))];
            barIdx = [{rest}, num2cell(shown)];
        end
        % Top layer: non-ROS processes seen in the log (light gray).
        layers = [layers, oth{r} * 100 / nc];
        names  = [names(:); {'other, visible (top-40)'}];
        colors = [colors; 0.80 0.80 0.80];

        % Figure: 1 x 4 tile grid; the stack takes 3 tiles, the bars 1.
        fig = figure('Name', ['CPU capacity - ' lab], 'Position', [100 100 1300 560]);
        tl = tiledlayout(fig, 1, 4, 'TileSpacing', 'compact', 'Padding', 'compact');
        title(tl, sprintf('Share of rover CPU capacity: %s (%d cores = 100%%)', lab, nc), 'Interpreter', 'none')
        subtitle(tl, {sprintf(['left: rate refined from %%CPU, %g s moving average, stacked by node; ' ...
            'gray = other, visible (non-ROS in top 40, a lower bound); %s = ROS2 total'], smoothWin_s, sty.inkName), ...
            sprintf('right: session mean from TIME (%c1 s per PID); %s diamond = refined from %%CPU', 177, sty.inkName)}, ...
            'Interpreter', 'none')
        % --- left: stacked area
        ax = nexttile(tl, [1 3]);  hold(ax, 'on')
        % base = running top of the stack; h collects one handle per layer
        % for the legend.
        base = zeros(size(mid));  h = gobjects(0);
        for j = 1:size(layers, 2)
            % Unobserved (NaN) intervals add nothing to the stack height and
            % are left undrawn for this layer (drawBand breaks there).
            v = layers(:, j);  top = base + fillmissing(v, 'constant', 0);
            hj = drawBand(ax, mid, base, top, ~isnan(v), colors(j,:), 0.9);
            if ~isempty(hj), h(end+1) = hj; h(end).DisplayName = names{j}; end %#ok<SAGROW>
            base = top;
        end
        % ROS2 total as a solid line over the stack.
        h(end+1) = plot(ax, mid, rosTot, '-', 'Color', sty.ink, 'LineWidth', 1.6, 'DisplayName', 'ROS2 total');
        % y range: at least 25%, rounded up to the next 5%; mark 100% if reached.
        yTop = max(25, ceil(max(base) / 5) * 5);
        if yTop >= 100, yline(ax, 100, '--', '100%', 'HandleVisibility', 'off'); end
        hold(ax, 'off');  ylim(ax, [0 yTop]);  xlim(ax, [e(1) e(end)]);  grid(ax, 'on');  box(ax, 'on')
        xlabel(ax, xlab);  ylabel(ax, '% of rover CPU (all cores = 100%)')
        legend(ax, h, 'Location', 'north', 'NumColumns', 3, 'Interpreter', 'none', 'FontSize', 7);

        % right: session means, ascending so the largest sit next to the total
        % val = mean % of rover from TIME, err = +/- 1 s per PID of TIME
        % quantisation, ref = mean from the refined CPU. The last entry of
        % each is the ROS2 total (all computed nodes).
        val = [cellfun(tSec, barIdx(:)); tSec(has)] / dT / nc * 100;
        err = [cellfun(tPid, barIdx(:)); tPid(has)] / dT / nc * 100;
        ref = [cellfun(tRef, barIdx(:)); tRef(has)] / dT / nc * 100;
        % Bar names/colours: the stack layers minus "other", plus the total.
        bnames = [names(1:end-1); {'ROS2 total'}];  bcol = [colors(1:end-1,:); 0.3 + 0.4 * sty.ink];
        % Sort the nodes ascending by value and keep the total last (on top).
        [~, o] = sort(val(1:end-1));  o = [o; numel(val)];
        ax2 = nexttile(tl);  hold(ax2, 'on')
        % One barh call per bar so each can have its own colour.
        for j = 1:numel(o)
            barh(ax2, j, val(o(j)), 0.7, 'FaceColor', bcol(o(j),:), 'EdgeColor', sty.edge);
        end
        yb = (1:numel(o)).';
        % TIME error bars and the refined-value diamonds.
        errorbar(ax2, val(o), yb, err(o), 'horizontal', 'Color', sty.ink, 'LineStyle', 'none', 'CapSize', 4);
        plot(ax2, ref(o), yb, 'd', 'Color', sty.ink, 'MarkerFaceColor', sty.ink, 'MarkerSize', 4);
        % Leave 35% headroom on the x axis for the value labels.
        xm = max(val + err) * 1.35;
        text(ax2, val(o) + err(o) + xm*0.02, yb, compose('%.1f%%', val(o)), 'FontSize', 7);
        hold(ax2, 'off');  xlim(ax2, [0 xm]);  ylim(ax2, [0.4 numel(o) + 0.6]);  grid(ax2, 'on');  box(ax2, 'on')
        yticks(ax2, 1:numel(o));  yticklabels(ax2, bnames(o));  set(ax2, 'TickLabelInterpreter', 'none')
        xlabel(ax2, 'session mean (% of rover)')
        if saveFigures, savePng(fig, sesDir, ['session_' lab '_capacity' sfx]); nSaved = nSaved + 1; end
    end

    % ------------------------------------- 6. session_<label>_ratio.png
    % Heatmap: rows = nodes, columns = intervals, colour = current smoothed
    % rate divided by the node's lifetime-average rate (log2 scale).
    if want.ratio
        nS = numel(shown);
        % Sm / Lf: nodes x intervals matrices of smoothed rate and lifetime
        % average (each node's column vector transposed into a row).
        Sm = cell2mat(cellfun(@(s) s.sm.',   ser(r, shown).', 'UniformOutput', false));
        Lf = cell2mat(cellfun(@(s) s.life.', ser(r, shown).', 'UniformOutput', false));
        ok = ~isnan(Sm) & Lf > 0;                        % observed, lifetime average defined
        % C = log2(ratio), clipped to [-2, 2] = [1/4x, 4x].
        C = NaN(size(Sm));                               % NaN = gray; clip only valid cells
        C(ok) = min(2, max(-2, log2(max(Sm(ok), 0) ./ Lf(ok))));   % zero rate -> -Inf -> 1/4x
        % Diverging colormap: blue (ratio < 1) -> white (= 1) -> red (> 1).
        nh = 128;  u = linspace(0, 1, nh).';
        blue = [0.13 0.40 0.67];  red = [0.70 0.09 0.17];
        cmap = [blue + (1 - blue) .* u; 1 - (1 - red) .* u(2:end)];   % blue -> white -> red
        % Figure height grows with the number of nodes (320 to 880 px).
        fig = figure('Name', ['Rate ratio - ' lab], 'Position', [60 60 1100 min(880, max(320, 170 + 30*nS))]);
        ax = axes(fig);
        % pcolor, not imagesc: cell k spans exactly e(k)..e(k+1) even when
        % snapshot gaps differ; NaN cells are not drawn (axes colour shows)
        % pcolor drops the last row/column of its input, so C is padded with
        % one NaN column and row; y edges 0.5..nS+0.5 centre row i on y = i.
        hp = pcolor(ax, e, 0.5:1:nS + 0.5, [C NaN(nS, 1); NaN(1, numel(e))]);
        hp.EdgeColor = 'none';
        % Gray axes background shows through the NaN (unobserved) cells;
        % reversed y puts the busiest node at the top.
        set(ax, 'Color', sty.gray, 'YDir', 'reverse', 'TickLabelInterpreter', 'none', 'Layer', 'top');
        colormap(ax, cmap);  clim(ax, [-2 2]);
        % Colorbar ticks at log2 = -2..2, labelled <=1/4x, 1/2x, 1x, 2x, >=4x
        % (char 8804 = <=, 8805 = >=, 188 = 1/4, 189 = 1/2, 215 = x).
        cb = colorbar(ax);  cb.Ticks = -2:2;
        cb.TickLabels = {[char(8804) char(188) char(215)], [char(189) char(215)], ['1' char(215)], ...
                         ['2' char(215)], [char(8805) '4' char(215)]};
        cb.Label.String = 'current / lifetime average';
        yticks(ax, 1:nS);  yticklabels(ax, nodes(shown));  xlim(ax, [e(1) e(end)]);  ylim(ax, [0.5 nS + 0.5])
        title(ax, "Current CPU rate / lifetime average: " + lab, 'Interpreter', 'none')
        subtitle(ax, {sprintf('current = rate refined from %%CPU, %g s moving average; lifetime = ps %%CPU', ...
            smoothWin_s), ['red = busier than since launch, blue = quieter (zero = ' char(8804) char(188) char(215) ...
            '), gray = unobserved or 0.0% lifetime; rows by total CPU']}, 'Interpreter', 'none')
        xlabel(ax, xlab)
        if saveFigures, savePng(fig, sesDir, ['session_' lab '_ratio' sfx]); nSaved = nSaved + 1; end
    end
end
if saveFigures, fprintf('\nWrote %d PNGs to %s (a folder per node and per session)\n', nSaved, outDir); end
if batchStartupOptionUsed, close all force, end   % lets "matlab -batch" exit

%% =================================================== local functions
function P = pidList(M)
% Split rows [dc cpu_s pid pcpu] by PID: struct array with dc, time, pcpu
% (sorted by collection, one row per collection).
    pids = unique(M(:,3));
    % One struct element per PID, fields filled in the loop.
    P = struct('pid', num2cell(pids), 'dc', [], 'time', [], 'pcpu', []);
    for p = 1:numel(pids)
        % This PID's rows, sorted by collection number.
        R = sortrows(M(M(:,3) == pids(p), :), 1);
        % Drop duplicate rows for the same collection (keeps the first).
        [~, iu] = unique(R(:,1));  R = R(iu, :);
        P(p).dc = R(:,1);  P(p).time = R(:,2);  P(p).pcpu = R(:,4);
    end
end

function S = nodeSeries(D, e, idx)
% One node in one run, same definitions as the Clanker plots.
%   cum   per PID: TIME minus its first sighted TIME, held between sightings,
%         summed over PIDs (values at the node's sightings S.dc)
%   rate  interval k = e(k)..e(k+1): each PID's increment between its own
%         consecutive sightings, spread over that gap, summed; NaN = no PID
%         brackets the interval (unobserved)
%   cover fraction of the node's PIDs bracketing interval k
%   life  lifetime-average rate: sum of bracketing PIDs' ps %CPU / 100
    n = numel(e);
    % This node's rows, reduced to [dc cpu pid pcpu] and split by PID.
    S.P = pidList(D(D(:,4) == idx, [1 2 3 5]));
    % nP = number of PIDs, pids = their ids, dc = collections where ANY of
    % the node's PIDs was seen.
    S.nP = numel(S.P);  S.pids = [S.P.pid];  S.dc = unique(D(D(:,4) == idx, 1));
    % held = summed cumulative CPU at every collection; rate / life / nBr are
    % per interval (n-1 of them); nBr counts PIDs bracketing each interval.
    held = zeros(n, 1);  rate = zeros(n-1, 1);  life = rate;  nBr = rate;  S.total = 0;
    for p = 1:S.nP
        dc = S.P(p).dc;  tm = S.P(p).time;  pc = S.P(p).pcpu;
        % Cumulative CPU of this PID: TIME - first TIME at its sightings,
        % carried forward between sightings, 0 before its first sighting.
        h = NaN(n, 1);  h(dc) = tm - tm(1);  h = fillmissing(h, 'previous');  h(isnan(h)) = 0;
        held = held + h;
        % For each pair of consecutive sightings j, j+1 of this PID:
        for j = 1:numel(dc) - 1
            % k = the intervals between those two sightings (more than one
            % if the PID was missing from the collections in between).
            k = (dc(j):dc(j+1)-1).';
            % Average rate over the gap = TIME increase / elapsed time,
            % added to every interval in the gap.
            rate(k) = rate(k) + (tm(j+1) - tm(j)) / (e(dc(j+1)) - e(dc(j)));
            % %CPU linearly interpolated at each interval's two ends; their
            % mean / 100 = lifetime-average rate (cores) over that interval.
            q = interp1(e(dc(j:j+1)), pc(j:j+1), e([k; k(end)+1]));
            life(k) = life(k) + (q(1:end-1) + q(2:end)) / 200;
            nBr(k) = nBr(k) + 1;
        end
        % Total CPU used by this PID during the log (last - first TIME).
        S.total = S.total + tm(end) - tm(1);
    end
    % Cumulative values only at the node's own sightings (for stair plots).
    S.cum = held(S.dc);
    % Intervals no PID brackets are unknown, not zero.
    rate(nBr == 0) = NaN;  life(nBr == 0) = NaN;
    S.rate = rate;  S.life = life;  S.cover = nBr / max(S.nP, 1);
end

function [cpu, err, a, R] = refineCpu(t, time_s, pcpu, qz)
% Sharper CPU time of one PID. t = sighting times since its first sighting.
% ps %CPU = 100*CPU/age, cut to 0.1: the true value is in
% [pcpu - qz.dLo, pcpu + qz.dHi) (procps truncates: dLo = 0, dHi = 0.1), and
% TIME is CPU cut to whole seconds. So each sighting k bounds the age a at the
% first sighting (qz.ts = timestamp resolution):
%     100*time_k/(pcpu_k+dHi) - t_k - ts <= a <= 100*(time_k+1)/(pcpu_k-dLo) - t_k + ts
% Intersect over k and take the midpoint. At that age each sighting bounds
% CPU to a box: TIME's whole second intersected with %CPU's 0.1 step. CPU
% never decreases, so each box is also cut by the boxes before it (running
% max of the lower ends) and after it (running min of the upper ends);
% cpu_k = middle of the cut box. Both ends are nondecreasing, so cpu is too.
% Falls back to TIME + 0.5 +/- 0.5 for every row of the PID if any row has
% pcpu = 0, if the age intersection is empty or unbounded, if no
% nondecreasing fit exists, or if the refined error reaches 0.5 s (no sharper
% than TIME: an old PID, or an idle one whose age is barely bounded). Per
% PID, not per row: mixing the two estimates would put false steps into its
% rate. R.nClip = rows whose %CPU box was cut by TIME or by monotonicity.
    % pLo..pHi = range the true %CPU can be in at each sighting.
    n = numel(time_s);  pLo = pcpu - qz.dLo;  pHi = pcpu + qz.dHi;
    % Per-sighting lower / upper bounds on the age at first sighting (the
    % inequality in the header). pLo <= 0 gives no upper bound.
    lo = 100 * time_s ./ pHi - t - qz.ts;
    hi = 100 * (time_s + 1) ./ pLo - t + qz.ts;  hi(pLo <= 0) = Inf;
    % Intersect all sightings' bounds (age can't be negative).
    aLo = max([0; lo]);  aHi = min([Inf; hi]);
    % Decide up front whether refinement is possible at all.
    if any(pcpu <= 0),     R.reason = '%CPU = 0';
    elseif aLo > aHi,      R.reason = 'no consistent age';
    elseif ~isfinite(aHi), R.reason = 'age unbounded';
    else,                  R.reason = '';
    end
    % Default (fallback) answer: middle of TIME's whole-second step, +/- 0.5 s.
    cpu = time_s + 0.5;  err = 0.5 * ones(n, 1);  R.e0 = err;  R.nClip = 0;  a = NaN;  da = 0;
    if isempty(R.reason)
        % Age estimate = middle of the feasible range, +/- half its width;
        % age at each sighting = a + time since first sighting.
        a = (aLo + aHi) / 2;  da = (aHi - aLo) / 2;  age = a + t;
        % CPU range implied by %CPU at that age (widened by timestamp resolution).
        bLo = pLo .* (age - qz.ts) / 100;  bHi = pHi .* (age + qz.ts) / 100;   % %CPU box
        % Intersect with TIME's range [time, time+1).
        L = max(time_s, bLo);  U = min(time_s + 1, bHi);                       % and TIME's
        % Enforce "CPU never decreases": lower ends can only rise (running
        % max forward), upper ends can only fall going backward (running min
        % from the end).
        Lm = cummax(L);  Um = flip(cummin(flip(U)));                           % nondecreasing
        if any(Lm > Um)
            R.reason = 'no nondecreasing fit';
        else
            % e0 = half-width of each box; ee adds the effect of the age
            % uncertainty da on CPU (d CPU / d age = %CPU / 100).
            e0 = (Um - Lm) / 2;  ee = e0 + pcpu * da / 100;
            if max(ee) >= 0.5
                R.reason = 'refined error >= 0.5 s';
            else
                % Accept: CPU = centre of each box.
                cpu = (Lm + Um) / 2;  err = ee;  R.e0 = e0;
                % Count rows where TIME or monotonicity narrowed the %CPU box.
                R.nClip = nnz(Lm > bLo | Um < bHi);
            end
        end
        % Any late failure also reverts the age outputs to "unknown".
        if ~isempty(R.reason), a = NaN;  da = 0; end
    end
    R.da = da;  R.fallback = ~isempty(R.reason);
    % Sanity check: whichever estimate was used must be nondecreasing.
    assert(all(diff(cpu) >= 0), 'plotRos2Procs:refine', 'refined CPU time decreases');
end

function [thin, sm, smErr, refTotal, info] = refinedRates(P, e, W, qz)
% Refined rates of a set of PIDs, spread over each PID's own gaps and summed.
% thin = per interval; sm = moving average over ~W s (window clipped to each
% PID's span) with +/- error from the window ends. qz: see refineCpu.
    % mid = interval centres; kk = interval indices 1..n-1.
    n = numel(e);  mid = (e(1:end-1) + e(2:end)) / 2;  kk = (1:n-1).';
    % Moving-average window for interval k, as collection indices ka..kb:
    % ka = last collection at or before mid(k) - W/2 (but no later than k),
    % kb = first collection at or after mid(k) + W/2 (but at least k+1),
    % so the window always contains interval k itself. 1e-6 absorbs rounding.
    ka = arrayfun(@(k) max([1; find(e <= mid(k) - W/2 + 1e-6, 1, 'last')]), kk);  ka = min(ka, kk);
    kb = arrayfun(@(k) min([n; find(e >= mid(k) + W/2 - 1e-6, 1, 'first')]), kk); kb = max(kb, kk + 1);
    thin = zeros(n-1, 1);  sm = thin;  smErr = thin;  nBr = thin;  refTotal = 0;
    % Empty struct array with the per-PID diagnostic fields.
    info = struct('pid', {}, 'a', {}, 'da', {}, 'nClip', {}, 'n', {}, 'fallback', {}, 'reason', {});
    for p = 1:numel(P)
        dc = P(p).dc;
        % Refine this PID's CPU at its sightings (times relative to its first).
        [cpu, ~, a, R] = refineCpu(e(dc) - e(dc(1)), P(p).time, P(p).pcpu, qz);
        info(end+1) = struct('pid', P(p).pid, 'a', a, 'da', R.da, 'nClip', R.nClip, ...
            'n', numel(dc), 'fallback', R.fallback, 'reason', R.reason); %#ok<AGROW>
        % A single sighting gives no rate.
        if numel(dc) < 2, continue, end
        % Put the PID on every collection of its span (first..last sighting),
        % linearly interpolating across collections where it was missing.
        % o converts collection index k to grid index k - o.
        g = (dc(1):dc(end)).';  o = dc(1) - 1;              % grid of this PID's span
        % Cg = refined CPU, Eg = its box half-width, Qg = %CPU, on that grid.
        Cg = interp1(e(dc), cpu, e(g));  Eg = interp1(e(dc), R.e0, e(g));
        Qg = interp1(e(dc), P(p).pcpu, e(g));
        for k = dc(1):dc(end) - 1
            % Thin rate: CPU increase across interval k / its length.
            thin(k) = thin(k) + (Cg(k+1-o) - Cg(k-o)) / (e(k+1) - e(k));
            % Window ends i..j (grid indices), clipped to the PID's span,
            % and the window's length in seconds.
            i = max(ka(k), dc(1)) - o;  j = min(kb(k), dc(end)) - o;  dtw = e(j+o) - e(i+o);
            % Smoothed rate: CPU increase across the window / window length.
            sm(k)    = sm(k) + (Cg(j) - Cg(i)) / dtw;
            % Its error: box half-widths at both ends plus the part of the age
            % uncertainty that doesn't cancel between the ends.
            smErr(k) = smErr(k) + (Eg(i) + Eg(j) + abs(Qg(j) - Qg(i)) * R.da / 100) / dtw;
            nBr(k)   = nBr(k) + 1;
        end
        refTotal = refTotal + cpu(end) - cpu(1);
    end
    % Intervals no PID covers are unknown, not zero.
    thin(nBr == 0) = NaN;  sm(nBr == 0) = NaN;  smErr(nBr == 0) = NaN;
end

function drawRateTile(ax, e, s, yMax, sty)
% One rate tile: TIME bars (full / partial / unobserved), refined thin line,
% moving average with band, dashed lifetime average.
    % Interval start / end / centre times.
    x0 = e(1:end-1);  x1 = e(2:end);  mid = (x0 + x1) / 2;
    % Classify intervals: unobserved (no PID), partial (some of the node's
    % PIDs missing), full (all PIDs bracket it).
    unobs = isnan(s.rate);  part = ~unobs & s.cover < 1;  full = ~unobs & ~part;
    hold(ax, 'on')
    % Unobserved intervals: translucent gray, full tile height.
    drawBars(ax, x0(unobs), x1(unobs), yMax * ones(nnz(unobs), 1), sty.gray, 0.35);
    % TIME-based rate bars: light blue for partial, blue for full.
    drawBars(ax, x0(part),  x1(part),  s.rate(part), sty.partial, 1, sty.edge);
    drawBars(ax, x0(full),  x1(full),  s.rate(full), sty.bar,     1, sty.edge);
    % Refined layers exist only if the refinement was run (needRefine).
    if isfield(s, 'sm')
        % +/- band around the moving average.
        drawBand(ax, mid, s.sm - s.smErr, s.sm + s.smErr, ~isnan(s.sm), sty.refined, 0.3);
        % Thin refined rate as steps (last value repeated to close the step).
        stairs(ax, [x0; x1(end)], [s.thin; s.thin(end)], 'Color', sty.refined, 'LineWidth', 0.6);
        % Thick moving average and dashed lifetime average.
        plot(ax, mid, s.sm, '-', 'Color', sty.refined, 'LineWidth', 2.2);
        plot(ax, mid, s.life, '--', 'Color', sty.life, 'LineWidth', 1.1);
    end
    hold(ax, 'off')
    if e(end) > 0, xlim(ax, [0 e(end)]); end
    ylim(ax, [0 yMax]);  box(ax, 'on');  grid(ax, 'on')
end

function y = rateAxisMax(S)
% Shared y limit: largest bar / refined value, up to the next 0.1, >= 0.5.
    % Per series: max over TIME rate, thin refined rate and top of the band
    % (getOr returns 0 for fields that don't exist, i.e. no refinement).
    v = cellfun(@(s) max([0; s.rate(:); getOr(s, 'thin'); getOr(s, 'sm') + getOr(s, 'smErr')], [], 'omitnan'), S);
    % Round up to 0.1 (the -1e-9 stops e.g. 0.3 rounding up to 0.4).
    y = max(0.5, ceil(10 * max(v) - 1e-9) / 10);
end

function v = getOr(s, f)
% s.(f) as a column if the field exists, else 0.
    if isfield(s, f), v = s.(f)(:); else, v = 0; end
end

function drawBars(ax, x0, x1, h, color, alpha, edgeColor)
% One patch per interval [x0, x1] x [0, h]: area = rate * dt = CPU.
    if nargin < 7, edgeColor = 'none'; end
    if isempty(x0), return, end
    % Each column of the X/Y matrices is one rectangle's 4 corners
    % (bottom-left, bottom-right, top-right, top-left); one patch call
    % draws all of them.
    patch(ax, [x0 x1 x1 x0].', [0*h 0*h h h].', color, 'EdgeColor', edgeColor, ...
        'LineWidth', 0.75, 'FaceAlpha', alpha);
end

function h = drawBand(ax, x, lo, hi, ok, color, alpha)
% Shaded band between lo and hi, broken where ok is false. Returns the first
% patch (for the legend) or [] if nothing was drawn.
    % Find runs of consecutive true values in ok: s0 = start index, s1 = end
    % index of each run (diff of the padded logical marks +1 / -1 edges).
    h = [];  d = diff([false; ok(:); false]);  s0 = find(d == 1);  s1 = find(d == -1) - 1;
    for j = 1:numel(s0)
        i = (s0(j):s1(j)).';
        % Polygon: along the lower edge forward, back along the upper edge.
        p = patch(ax, [x(i); flipud(x(i))], [lo(i); flipud(hi(i))], color, ...
            'EdgeColor', 'none', 'FaceAlpha', alpha);
        % Only the first segment gets a legend entry.
        if isempty(h), h = p; else, p.HandleVisibility = 'off'; end
    end
end

function n = safeName(s)
% Make a string safe for file/folder names: anything other than letters,
% digits, _, - and . becomes _.
    n = regexprep(s, '[^\w\-.]', '_');
end

function savePng(fig, outDir, name)
% Write fig to outDir\name.png at 200 dpi, creating the folder if needed.
    if ~isfolder(outDir), mkdir(outDir); end
    exportgraphics(fig, fullfile(outDir, [name '.png']), 'Resolution', 200);
end
