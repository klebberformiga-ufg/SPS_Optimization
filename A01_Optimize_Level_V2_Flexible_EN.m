%% ========================================================================
% PUMPING OPTIMIZATION - FLEXIBLE PERIODS WITH ON/OFF RULES
% Updated Version for Inflow_Data_V5
% Variables: Start times + ON/OFF levels + Flow rates
% ========================================================================

clear all; close all; clc;

%% ========================================================================
% TIME INTERVAL CONFIGURATION FOR OPTIMIZATION
% ========================================================================
% Define the data period to be used in optimization
% Format: 'yyyy-MM-dd HH:mm:ss' or 'dd-MMM-yyyy HH:mm:ss'
% ========================================================================

% --- CONFIGURATION START ---
START_DATE = '2022-09-22 00:00:00'; % Initial date/time
END_DATE = '2022-09-23 00:00:00';   % Final date/time (1 day = 288 samples)

% Input file (output from Inflow_Data_V5.m)
INPUT_FILE = 'inflow_estimation_results_2022.csv';
% Alternative: 'robust_inflow_data.csv'
% --- CONFIGURATION END ---

%% ========================================================================
% PARALLEL PROCESSING CONFIGURATION
% ========================================================================
% Check if a pool is already active
if isempty(gcp('nocreate'))
    pool = parpool(6);
else
    pool = gcp('nocreate');
    fprintf('Parallel pool already active with %d workers\n', pool.NumWorkers);
end
tic

%% 1. DATA LOADING
fprintf('========================================\n');
fprintf('LOADING DATA\n');
fprintf('========================================\n\n');
fprintf('File: %s\n', INPUT_FILE);
fprintf('Period: %s to %s\n\n', START_DATE, END_DATE);

% Read file
if ~isfile(INPUT_FILE)
    error('File %s not found!', INPUT_FILE);
end
data = readtable(INPUT_FILE);

% Convert time column
if iscell(data.Timestamp) || isstring(data.Timestamp)
    data.Timestamp = datetime(data.Timestamp);
elseif isnumeric(data.Timestamp)
    data.Timestamp = datetime(data.Timestamp, 'ConvertFrom', 'datenum');
end

% Check available column names
fprintf('Available columns:\n');
disp(data.Properties.VariableNames');

% Identify flow columns (compatibility with different versions)
if ismember('Inflow_final_m3h', data.Properties.VariableNames)
    % MATLAB V5 output (inflow_estimation_results.csv)
    col_inflow = 'Inflow_final_m3h';
    col_outflow = 'Outflow_filled_m3h';
elseif ismember('Q_in_final', data.Properties.VariableNames)
    % Python output (robust_inflow_data.csv)
    col_inflow = 'Q_in_final';
    col_outflow = 'Vazao';
elseif ismember('Q_entrada_reconciliada', data.Properties.VariableNames)
    % Original file
    col_inflow = 'Q_entrada_reconciliada';
    col_outflow = 'Q_saida_reconciliada';
else
    error('Flow rate columns not found in file!');
end

fprintf('\nUsing columns:\n');
fprintf(' Inflow: %s\n', col_inflow);
fprintf(' Outflow: %s\n', col_outflow);

% Filter by defined time interval
start_datetime = datetime(START_DATE);
end_datetime = datetime(END_DATE);
time_mask = (data.Timestamp >= start_datetime) & (data.Timestamp < end_datetime);
filtered_data = data(time_mask, :);

if height(filtered_data) == 0
    error('No data found in specified interval!');
end

fprintf('\nRecords in interval: %d\n', height(filtered_data));
fprintf('Effective period: %s to %s\n', ...
    datestr(min(filtered_data.Timestamp)), ...
    datestr(max(filtered_data.Timestamp)));

% Extract flow rates
Q_inflow_m3h = filtered_data.(col_inflow);
Q_outflow_op_m3h = filtered_data.(col_outflow);

% Handle NaN values
Q_inflow_m3h(isnan(Q_inflow_m3h)) = 0;
Q_outflow_op_m3h(isnan(Q_outflow_op_m3h)) = 0;

% Convert to m3/s
Q_inflow = Q_inflow_m3h / 3600;
Q_outflow_op = Q_outflow_op_m3h / 3600;
Q_inflow = Q_inflow(:)';
Q_outflow_op = Q_outflow_op(:)';
n_data = length(Q_inflow);

fprintf('\nInflow - Min: %.4f m3/s, Max: %.4f m3/s, Mean: %.4f m3/s\n', ...
    min(Q_inflow), max(Q_inflow), mean(Q_inflow));
fprintf('Outflow - Min: %.4f m3/s, Max: %.4f m3/s, Mean: %.4f m3/s\n', ...
    min(Q_outflow_op), max(Q_outflow_op), mean(Q_outflow_op));

%% 2. SYSTEM PARAMETERS
L = 3750;           % Pipe length (m)
D = 0.6;            % Pipe diameter (m)
f = 0.02;           % Friction factor
g = 9.81;           % Gravity (m/s2)
gamma = 9810;       % Specific weight of water (N/m3)
elevation_diff = 73.5;  % Elevation difference (m)
efficiency = 0.85;      % Pump efficiency

% Reservoir geometry
area_level1 = 22.67;    % Area below transition (m2)
area_level2 = 1724;     % Area above transition (m2)
level_transition = 3.0; % Transition level (m)

% Reservoir volumes
volume_level1 = area_level1 * level_transition;
volume_level2 = area_level2 * (6.0 - level_transition);
max_total_volume = volume_level1 + volume_level2;

% Operating limits
initial_level = 5.0;
max_level = 6.0;
min_level = 0.0;
initial_volume = max_total_volume;
max_volume = max_total_volume;

% Pump flow rate limits
Q_pump_min_m3h = 500;
Q_pump_max_m3h = 1450;
Q_pump_min = Q_pump_min_m3h / 3600;
Q_pump_max = Q_pump_max_m3h / 3600;

% Electricity tariffs (R$/kWh)
normal_tariff = 0.67;
peak_tariff = 1.87;
peak_hour_start = 18;
peak_hour_end = 22;

% Time parameters
dt_minutes = 5;
n_samples_24h = (24 * 60) / dt_minutes;

% Adjust data for 24h multiple if necessary
if n_data < n_samples_24h
    fprintf('\nWarning: Insufficient data for 24h. Completing with zeros.\n');
    Q_inflow = [Q_inflow, zeros(1, n_samples_24h - n_data)];
    Q_outflow_op = [Q_outflow_op, zeros(1, n_samples_24h - n_data)];
    n_data = n_samples_24h;
end

fprintf('\nReservoir: Max volume = %.2f m3\n', max_total_volume);
fprintf('Pump flow rate: %.0f - %.0f m3/h\n', Q_pump_min_m3h, Q_pump_max_m3h);

%% 3. AUXILIARY FUNCTIONS
function level = volume_to_level(volume, area1, area2, level_trans)
    vol_level1 = area1 * level_trans;
    if volume <= vol_level1
        level = volume / area1;
    else
        volume_above = volume - vol_level1;
        level = level_trans + (volume_above / area2);
    end
end

%% 4. OPTIMIZATION PARAMETERS - FLEXIBLE PERIODS
% CONFIGURATION: Define the number of periods (min: 3, max: 10)
n_periods = 4; % Change this value between 3 and 10

% Validation
if n_periods < 3 || n_periods > 10
    error('Number of periods must be between 3 and 10');
end

% -------------------------------------------------------------------------
% DECISION VARIABLES (dynamic according to n_periods):
% x(1:n_periods-1) -> Start times of periods 2, 3, ..., n (period 1 always at 0h)
% x(n_periods : 2*n_periods-1) -> ON levels for each period
% x(2*n_periods : 3*n_periods-1) -> OFF levels for each period
% x(3*n_periods : 4*n_periods-1) -> Flow rates for each period
% -------------------------------------------------------------------------

n_variables = (n_periods - 1) + (3 * n_periods);

fprintf('\n========================================\n');
fprintf('OPTIMIZATION PARAMETERS\n');
fprintf('========================================\n');
fprintf('Number of periods: %d (flexible)\n', n_periods);
fprintf('Number of variables: %d\n', n_variables);
fprintf(' - Start times: %d (period 1 fixed at 0h)\n', n_periods-1);
fprintf(' - ON levels: %d\n', n_periods);
fprintf(' - OFF levels: %d\n', n_periods);
fprintf(' - Flow rates: %d\n\n', n_periods);

%% 5. BOUNDS FOR DECISION VARIABLES
lb = zeros(1, n_variables);
ub = ones(1, n_variables);

% Bounds for start times (periods 2, 3, ..., n_periods)
min_spacing = 1.0; % Minimum spacing between periods (hours)

for i = 1:(n_periods-1)
    lb(i) = i * min_spacing;
    ub(i) = 24 - (n_periods - i) * min_spacing;
end

% Bounds for ON levels
idx_on_start = n_periods;
idx_on_end = 2*n_periods - 1;
for i = idx_on_start:idx_on_end
    lb(i) = min_level + 1.5; % Minimum level with safety margin
    ub(i) = max_level;
end

% Bounds for OFF levels
idx_off_start = 2*n_periods;
idx_off_end = 3*n_periods - 1;
for i = idx_off_start:idx_off_end
    lb(i) = min_level;
    ub(i) = max_level - 0.2; % Maximum level with safety margin
end

% Bounds for flow rates
idx_q_start = 3*n_periods;
idx_q_end = 4*n_periods - 1;
for i = idx_q_start:idx_q_end
    lb(i) = Q_pump_min;
    ub(i) = Q_pump_max;
end

%% 6. CREATE STRUCT WITH PARAMETERS
params = struct();
params.Q_inflow = Q_inflow;
params.Q_outflow_op = Q_outflow_op;
params.dt_minutes = dt_minutes;
params.L = L; params.D = D; params.f = f; params.g = g;
params.gamma = gamma; params.elevation_diff = elevation_diff;
params.efficiency = efficiency;
params.area1 = area_level1;
params.area2 = area_level2;
params.level_transition = level_transition;
params.initial_volume = initial_volume;
params.max_volume = max_volume;
params.n_data = n_data;
params.normal_tariff = normal_tariff;
params.peak_tariff = peak_tariff;
params.peak_hour_start = peak_hour_start;
params.peak_hour_end = peak_hour_end;
params.n_periods = n_periods;

%% 7. MULTI-OBJECTIVE FUNCTION
function [obj, info] = multiobjective_function_flexible(x, params)
    % Decode decision variables (dynamic according to n_periods)
    n_per = params.n_periods;
    start_time = [0, x(1:(n_per-1))];
    level_ON = x(n_per:(2*n_per-1));
    level_OFF = x((2*n_per):(3*n_per-1));
    flow_rates = x((3*n_per):(4*n_per-1));

    % Constraint penalties
    penalties = 0;

    % 1. Ensure increasing order of times
    for i = 1:(params.n_periods-1)
        if start_time(i) >= start_time(i+1)
            penalties = penalties + 1e6;
        end
    end

    % 2. Ensure hysteresis (OFF < ON) for each period
    for i = 1:params.n_periods
        if level_OFF(i) >= level_ON(i)
            penalties = penalties + 1e6;
        end
    end

    % Pre-calculations for performance
    A_pipe = pi * (params.D/2)^2;
    coef_hf = params.f * (params.L/params.D) / (2*params.g);
    dt_seconds = params.dt_minutes * 60;
    power_factor = params.gamma / 1000 / params.efficiency;
    energy_factor = params.dt_minutes / 60;

    % Initialization
    pumping_cost = 0;
    volume = params.initial_volume;
    total_overflow_volume = 0;
    pump_state = 0;

    % Pre-allocated vectors
    time_hours_mod24 = mod((0:params.n_data-1) * params.dt_minutes / 60, 24);

    % Simulation
    for idx = 1:params.n_data
        hour = time_hours_mod24(idx);

        % Determine active period
        period = params.n_periods; % default value (last period)
        for p = 1:(params.n_periods-1)
            if hour < start_time(p+1)
                period = p;
                break;
            end
        end

        % Active period parameters
        N_ON = level_ON(period);
        N_OFF = level_OFF(period);
        Q_active = flow_rates(period);

        % Current tariff
        if hour >= params.peak_hour_start && hour < params.peak_hour_end
            tariff = params.peak_tariff;
        else
            tariff = params.normal_tariff;
        end

        % Current level
        if volume <= params.area1 * params.level_transition
            level = volume / params.area1;
        else
            level = params.level_transition + ...
                (volume - params.area1 * params.level_transition) / params.area2;
        end

        % ON/OFF control logic with hysteresis
        if level >= N_ON
            pump_state = 1;
        elseif level <= N_OFF
            pump_state = 0;
        end

        % Pumping flow rate
        if pump_state == 1
            Q_pump = Q_active;
            % Head loss and power
            V_pipe = Q_pump / A_pipe;
            hf = coef_hf * V_pipe^2;
            H_man = params.elevation_diff + hf;
            Power_kW = power_factor * Q_pump * H_man;
            % Cost
            pumping_cost = pumping_cost + Power_kW * energy_factor * tariff;
        else
            Q_pump = 0;
        end

        % Water balance
        volume_new = volume + (params.Q_inflow(idx) - Q_pump) * dt_seconds;

        % Check overflow
        if volume_new > params.max_volume
            total_overflow_volume = total_overflow_volume + (volume_new - params.max_volume);
            volume_new = params.max_volume;
        end

        volume = max(0, volume_new);
    end

    % Objectives
    obj = [pumping_cost + penalties, total_overflow_volume + penalties];

    % Info for debugging
    info.cost = pumping_cost;
    info.overflow = total_overflow_volume;
    info.penalties = penalties;
end

%% 8. RUN MULTI-OBJECTIVE OPTIMIZATION
fprintf('========================================\n');
fprintf('RUNNING GAMULTIOBJ OPTIMIZATION\n');
fprintf('========================================\n\n');

options = optimoptions('gamultiobj', ...
    'PopulationSize', 10000, ...
    'MaxGenerations', 1000, ...
    'ParetoFraction', 0.5, ...
    'FunctionTolerance', 1e-5, ...
    'Display', 'iter', ...
    'UseParallel', true, ...
    'PlotFcn', {@gaplotpareto});

% Objective function
fitnessFcn = @(x) multiobjective_function_flexible(x, params);

[x_pareto, fval_pareto, exitflag, output] = gamultiobj(fitnessFcn, n_variables, ...
    [], [], [], [], lb, ub, [], options);

fprintf('\nOptimization completed!\n');
fprintf('Solutions on Pareto front: %d\n', size(x_pareto, 1));

%% 9. VISUALIZE PARETO FRONT
figure('Position', [100 100 1200 500], 'Name', 'Pareto Front');

subplot(1,2,1);
scatter(fval_pareto(:,1), fval_pareto(:,2), 50, 'b', 'filled', 'MarkerFaceAlpha', 0.6);
xlabel('Pumping Cost (R$)', 'FontSize', 12);
ylabel('Overflow Volume (m^3)', 'FontSize', 12);
title('Pareto Front - Flexible Periods', 'FontSize', 14, 'FontWeight', 'bold');
grid on;

[min_cost, idx_min_cost] = min(fval_pareto(:,1));
[min_overflow, idx_min_overflow] = min(fval_pareto(:,2));

% Compromise point (minimum Euclidean distance)
fval_norm = (fval_pareto - min(fval_pareto)) ./ (max(fval_pareto) - min(fval_pareto) + 1e-10);
distances = sqrt(sum(fval_norm.^2, 2));
[~, idx_compromise] = min(distances);

hold on;
scatter(fval_pareto(idx_min_cost,1), fval_pareto(idx_min_cost,2), ...
    150, 'r', 'filled', 'MarkerEdgeColor', 'k', 'LineWidth', 2);
scatter(fval_pareto(idx_min_overflow,1), fval_pareto(idx_min_overflow,2), ...
    150, 'g', 'filled', 'MarkerEdgeColor', 'k', 'LineWidth', 2);
scatter(fval_pareto(idx_compromise,1), fval_pareto(idx_compromise,2), ...
    150, 'm', 'filled', 'MarkerEdgeColor', 'k', 'LineWidth', 2);
legend('Pareto Front', 'Min Cost', 'Min Overflow', 'Compromise', ...
    'Location', 'best', 'FontSize', 10);

subplot(1,2,2);
[sorted_cost, sort_idx] = sort(fval_pareto(:,1));
sorted_overflow = fval_pareto(sort_idx, 2);
plot(sorted_cost, sorted_overflow, 'b-o', 'LineWidth', 2, 'MarkerSize', 5);
xlabel('Cost (R$)', 'FontSize', 12);
ylabel('Overflow (m^3)', 'FontSize', 12);
title('Trade-off Curve', 'FontSize', 14, 'FontWeight', 'bold');
grid on;

%% 10. ANALYZE SOLUTIONS
fprintf('========================================\n');
fprintf('PARETO SOLUTIONS ANALYSIS\n');
fprintf('========================================\n\n');

fprintf('SOLUTION 1: Minimum Cost\n');
fprintf(' Cost: R$ %.2f | Overflow: %.2f m3\n', ...
    fval_pareto(idx_min_cost,1), fval_pareto(idx_min_cost,2));

fprintf('\nSOLUTION 2: Minimum Overflow\n');
fprintf(' Cost: R$ %.2f | Overflow: %.2f m3\n', ...
    fval_pareto(idx_min_overflow,1), fval_pareto(idx_min_overflow,2));

fprintf('\nSOLUTION 3: Compromise\n');
fprintf(' Cost: R$ %.2f | Overflow: %.2f m3\n\n', ...
    fval_pareto(idx_compromise,1), fval_pareto(idx_compromise,2));

%% 11. DETAIL SELECTED SOLUTION (MINIMUM OVERFLOW)
x_optimal = x_pareto(idx_min_overflow, :);
start_time_optimal = [0, x_optimal(1:(n_periods-1))];
level_ON_optimal = x_optimal(n_periods:(2*n_periods-1));
level_OFF_optimal = x_optimal((2*n_periods):(3*n_periods-1));
flow_rates_optimal = x_optimal((3*n_periods):(4*n_periods-1));

fprintf('========================================\n');
fprintf('OPTIMAL RULES (MINIMUM OVERFLOW)\n');
fprintf('========================================\n\n');

for p = 1:n_periods
    if p < n_periods
        duration = start_time_optimal(p+1) - start_time_optimal(p);
    else
        duration = 24 - start_time_optimal(p);
    end

    fprintf('PERIOD %d: %.2fh - %.2fh (%.1fh duration)\n', ...
        p, start_time_optimal(p), ...
        mod(start_time_optimal(p) + duration, 24), duration);
    fprintf(' Turn ON: %.2f m\n', level_ON_optimal(p));
    fprintf(' Turn OFF: %.2f m\n', level_OFF_optimal(p));
    fprintf(' Flow rate: %.0f m3/h\n\n', flow_rates_optimal(p)*3600);
end

%% 12. SIMULATE OPTIMIZED SOLUTION
fprintf('Simulating optimized solution...\n');

time_hours = (0:n_data-1) * dt_minutes / 60;
optimal_flow_vector = zeros(1, n_data);
optimal_volume = zeros(1, n_data);
optimal_level = zeros(1, n_data);
optimal_volume(1) = initial_volume;
optimal_level(1) = initial_level;
pump_state = 0;

for k = 1:n_data
    hour = mod(time_hours(k), 24);

    % Determine period
    period = n_periods;
    for p = 1:(n_periods-1)
        if hour < start_time_optimal(p+1)
            period = p;
            break;
        end
    end

    % ON/OFF control
    if optimal_level(k) >= level_ON_optimal(period)
        pump_state = 1;
    elseif optimal_level(k) <= level_OFF_optimal(period)
        pump_state = 0;
    end

    optimal_flow_vector(k) = pump_state * flow_rates_optimal(period);

    % Water balance
    if k < n_data
        volume_new = optimal_volume(k) + (Q_inflow(k) - optimal_flow_vector(k)) * dt_minutes * 60;
        optimal_volume(k+1) = max(0, min(volume_new, max_volume));
        optimal_level(k+1) = volume_to_level(optimal_volume(k+1), area_level1, area_level2, level_transition);
    end
end

fprintf('Level: min=%.2f m, max=%.2f m, final=%.2f m\n', ...
    min(optimal_level), max(optimal_level), optimal_level(end));

%% 13. VISUALIZATIONS
figure('Position', [50 50 1600 900], 'Name', 'Optimal Solution Analysis');

subplot(3,2,1);
plot(time_hours, Q_inflow*3600, 'b-', 'LineWidth', 1.5);
hold on;
plot(time_hours, optimal_flow_vector*3600, 'g-', 'LineWidth', 2);
xlabel('Time (h)'); ylabel('Flow Rate (m3/h)');
title('Flow Rates: Inflow vs Pumping');
legend('Inflow', 'Optimized Pump');
grid on;

subplot(3,2,2);
plot(time_hours, optimal_level, 'g-', 'LineWidth', 2);
hold on;
yline(max_level, 'r--', 'LineWidth', 1.5, 'Label', 'Max');
for p = 1:n_periods
    yline(level_ON_optimal(p), '--', 'LineWidth', 1, 'Alpha', 0.5);
    yline(level_OFF_optimal(p), ':', 'LineWidth', 1, 'Alpha', 0.5);
end
xlabel('Time (h)'); ylabel('Level (m)');
title('Reservoir Level');
grid on;

subplot(3,2,3);
plot(time_hours, optimal_volume, 'g-', 'LineWidth', 2);
hold on;
yline(max_volume, 'r--', 'LineWidth', 1.5);
xlabel('Time (h)'); ylabel('Volume (m3)');
title('Reservoir Volume');
grid on;

subplot(3,2,4);
periods_vector = zeros(1, n_data);
for k = 1:n_data
    hour = mod(time_hours(k), 24);
    for p = 1:(n_periods-1)
        if hour < start_time_optimal(p+1)
            periods_vector(k) = p;
            break;
        else
            periods_vector(k) = n_periods;
        end
    end
end
stairs(time_hours, periods_vector, 'LineWidth', 2);
xlabel('Time (h)'); ylabel('Active Period');
title('Control Periods Throughout the Day');
yticks(1:n_periods);
grid on;

subplot(3,2,5);
pump_vector = (optimal_flow_vector > 0.001);
area(time_hours, pump_vector, 'FaceColor', [0.3 0.7 0.3], 'FaceAlpha', 0.5);
xlabel('Time (h)'); ylabel('State');
title('Pump State (0=OFF, 1=ON)');
ylim([-0.1 1.1]);
yticks([0 1]);
yticklabels({'OFF', 'ON'});
grid on;

subplot(3,2,6);
peak_hour_vector = zeros(1, n_data);
for k = 1:n_data
    hour = mod(time_hours(k), 24);
    if hour >= peak_hour_start && hour < peak_hour_end
        peak_hour_vector(k) = 1;
    end
end
area(time_hours, peak_hour_vector, 'FaceColor', [1 0.5 0], 'FaceAlpha', 0.3);
hold on;
plot(time_hours, pump_vector*0.8, 'g-', 'LineWidth', 2);
xlabel('Time (h)'); ylabel('State');
title('Operation vs Peak Hours');
legend('Peak Hours', 'Pump ON');
ylim([-0.1 1.1]);
grid on;

sgtitle(sprintf('Complete Analysis - Period: %s to %s', START_DATE, END_DATE), ...
    'FontSize', 14, 'FontWeight', 'bold');

%% 14. SAVE RESULTS
fprintf('\nSaving results...\n');

results_table = table();
results_table.Period = (1:n_periods)';
results_table.Start_h = start_time_optimal';
if n_periods > 1
    results_table.End_h = [start_time_optimal(2:end)'; 24];
else
    results_table.End_h = 24;
end
results_table.Level_ON_m = level_ON_optimal';
results_table.Level_OFF_m = level_OFF_optimal';
results_table.FlowRate_m3h = round(flow_rates_optimal' * 3600, 0);

try
    % Save configuration used
    config_str = sprintf('Period_%s_to_%s', ...
        datestr(start_datetime, 'yyyy-mm-dd'), datestr(end_datetime, 'yyyy-mm-dd'));

    writetable(results_table, ['optimization_flexible_periods_' config_str '.csv']);

    pareto_table = table();
    pareto_table.Solution = (1:size(x_pareto,1))';
    pareto_table.Cost_BRL = fval_pareto(:,1);
    pareto_table.Overflow_m3 = fval_pareto(:,2);
    writetable(pareto_table, ['pareto_front_' config_str '.csv']);

    saveas(gcf, ['analysis_flexible_periods_' config_str '.png']);
    fprintf('Files saved successfully!\n');
catch ME
    fprintf('Error saving files: %s\n', ME.message);
end

fprintf('\n========================================\n');
fprintf('PROCESSING COMPLETED\n');
fprintf('========================================\n');
toc
