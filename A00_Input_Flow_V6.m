%% ====================================================================
%  INFLOW ESTIMATION FOR WASTEWATER PUMPING STATION
%  Mass Balance Approach with Robust Data Treatment
%  VERSION 7 - Enhanced Sensor Failure Detection
%  ====================================================================
%  Based on:
%  - Quattrociocchi et al. (2023): Mass balance and moving average filter
%  - Filipe et al. (2019): Data-driven preprocessing
%  - Tanaka & Tatano (2000): Estimation error analysis
%  
%  V7 Improvements over V6:
%  - Automatic detection of frozen values (SCADA communication failure)
%  - Detection of suspicious zeros (Q=0 when levels are frozen)
%  - Daily quality report with flagged problematic days
%  - Enhanced gap filling with pattern-based reconstruction
%  ====================================================================

clear; clc; close all;

%% ====================================================================
% 1. SYSTEM CONFIGURATION
% ====================================================================
fprintf('======================================================================\n');
fprintf('INFLOW ESTIMATION - WASTEWATER PUMPING STATION\n');
fprintf('VERSION 7 - Enhanced Sensor Failure Detection\n');
fprintf('======================================================================\n\n');

% Tank geometry
AREA_01 = 22.67;    % m² - primary tank cross-sectional area
AREA_02 = 1724;     % m² - secondary tank cross-sectional area
DEPTH_01 = 6.0;     % m  - primary tank maximum depth
DEPTH_02 = 3.0;     % m  - secondary tank maximum depth
CONNECTION_LEVEL = 3; % m - level at which tanks connect

% Processing parameters
DT = 5 / 60;                    % sampling interval in hours (5 min)
FAILURE_CODE = -99;             % failure code in raw data
LEVEL_1_MAX =  6;               % maximum acceptable Level 1 (m)
SMOOTHING_WINDOW = 7;           % moving average window (Quattrociocchi, 2023)
MAD_THRESHOLD = 4.0;            % MAD outlier threshold

% Gap filling parameters
MAX_INTERP_SAMPLES = 10;         % Maximum gap size for interpolation (6 samples = 30 min)
MAX_INTERP_MINUTES = MAX_INTERP_SAMPLES * 5;  % 30 minutes

% NEW: Sensor failure detection parameters
FROZEN_THRESHOLD = 6;           % Samples with identical values to flag as frozen (30 min)
FROZEN_TOLERANCE = 0.001;       % Tolerance for considering values equal
ZERO_WITH_FROZEN_IS_FAILURE = true;  % Treat Q=0 with frozen levels as sensor failure
MIN_EXPECTED_FLOW = 50;         % m³/h - Minimum expected flow (lower values when frozen = suspicious)
DAILY_ZERO_PCT_THRESHOLD = 30;  % Flag days with >30% zero readings

fprintf('System Configuration:\n');
fprintf('   Primary tank: Area = %.2f m², Depth = %.1f m\n', AREA_01, DEPTH_01);
fprintf('   Secondary tank: Area = %.0f m², Depth = %.1f m\n', AREA_02, DEPTH_02);
fprintf('   Sampling interval: %d min\n', DT*60);
fprintf('   Smoothing window: %d samples\n', SMOOTHING_WINDOW);
fprintf('   Max interpolation gap: %d min (%d samples)\n', MAX_INTERP_MINUTES, MAX_INTERP_SAMPLES);
fprintf('   Frozen detection threshold: %d samples (%d min)\n', FROZEN_THRESHOLD, FROZEN_THRESHOLD*5);
fprintf('\n');

%% ====================================================================
% 2. LOAD DATA
% ====================================================================
fprintf('1. LOADING DATA...\n');

input_file = 'Dados_Entrada_2022.xlsx';

if ~isfile(input_file)
    error('   ERROR: File %s not found!', input_file);
end

opts = detectImportOptions(input_file);
opts.DataRange = 'A2';
opts.VariableNamingRule = 'preserve';
df = readtable(input_file, opts);

df.Properties.VariableNames = {'Tempo', 'Vazao_m3h', 'Nivel_1_m', 'Nivel_2_m'};

% Convert datetime
if ~isdatetime(df.Tempo)
    try
        df.Tempo = datetime(df.Tempo, 'ConvertFrom', 'excel');
    catch
        df.Tempo = datetime(df.Tempo);
    end
end

% Convert to numeric if cell array
if iscell(df.Vazao_m3h) || isstring(df.Vazao_m3h)
    df.Vazao_m3h = str2double(df.Vazao_m3h);
end
if iscell(df.Nivel_1_m) || isstring(df.Nivel_1_m)
    df.Nivel_1_m = str2double(df.Nivel_1_m);
end
if iscell(df.Nivel_2_m) || isstring(df.Nivel_2_m)
    df.Nivel_2_m = str2double(df.Nivel_2_m);
end

% Sort by time
df = sortrows(df, 'Tempo');

fprintf('   Records loaded: %d\n', height(df));
fprintf('   Period: %s to %s\n', datestr(min(df.Tempo)), datestr(max(df.Tempo)));

%% ====================================================================
% 3. DATA QUALITY TREATMENT
% ====================================================================
fprintf('\n2. DATA QUALITY TREATMENT...\n');

% 3.1 Store original values
df.Vazao_orig = df.Vazao_m3h;
df.Nivel_1_orig = df.Nivel_1_m;
df.Nivel_2_orig = df.Nivel_2_m;

% 3.2 Replace failure codes with NaN
df.Vazao = double(df.Vazao_m3h);
df.Nivel_1 = double(df.Nivel_1_m);
df.Nivel_2 = double(df.Nivel_2_m);

df.Vazao(df.Vazao == FAILURE_CODE) = NaN;
df.Nivel_1(df.Nivel_1 == FAILURE_CODE) = NaN;
df.Nivel_2(df.Nivel_2 == FAILURE_CODE) = NaN;

% 3.3 Remove anomalous level readings (sensor error)
df.Nivel_1(df.Nivel_1 > LEVEL_1_MAX) = NaN;

n_fail_vazao = sum(isnan(df.Vazao));
n_fail_n1 = sum(isnan(df.Nivel_1));
n_fail_n2 = sum(isnan(df.Nivel_2));

fprintf('   Failure codes replaced (-99 and anomalous):\n');
fprintf('     Outflow: %d (%.1f%%)\n', n_fail_vazao, 100*n_fail_vazao/height(df));
fprintf('     Level 1: %d (%.1f%%)\n', n_fail_n1, 100*n_fail_n1/height(df));
fprintf('     Level 2: %d (%.1f%%)\n', n_fail_n2, 100*n_fail_n2/height(df));

%% ====================================================================
% 3.4 SENSOR FAILURE DETECTION (NEW IN V7)
% ====================================================================
fprintf('\n3. SENSOR FAILURE DETECTION (V7)...\n');

n_total = height(df);

% Initialize failure flags
df.Is_Frozen_L1 = false(n_total, 1);
df.Is_Frozen_L2 = false(n_total, 1);
df.Is_Frozen_Both = false(n_total, 1);
df.Is_Suspicious_Zero = false(n_total, 1);
df.Sensor_Failure = false(n_total, 1);

% -------------------------------------------------------------------------
% 3.4.1 Detect frozen values (levels that don't change for > FROZEN_THRESHOLD)
% -------------------------------------------------------------------------
fprintf('   Detecting frozen values...\n');

% Detect frozen Level 1
for k = FROZEN_THRESHOLD:n_total
    window_L1 = df.Nivel_1(k-FROZEN_THRESHOLD+1:k);
    if all(~isnan(window_L1))
        range_L1 = max(window_L1) - min(window_L1);
        if range_L1 < FROZEN_TOLERANCE
            df.Is_Frozen_L1(k) = true;
        end
    end
end

% Detect frozen Level 2
for k = FROZEN_THRESHOLD:n_total
    window_L2 = df.Nivel_2(k-FROZEN_THRESHOLD+1:k);
    if all(~isnan(window_L2))
        range_L2 = max(window_L2) - min(window_L2);
        if range_L2 < FROZEN_TOLERANCE
            df.Is_Frozen_L2(k) = true;
        end
    end
end

% Both levels frozen simultaneously = strong indicator of SCADA failure
df.Is_Frozen_Both = df.Is_Frozen_L1 & df.Is_Frozen_L2;

n_frozen_L1 = sum(df.Is_Frozen_L1);
n_frozen_L2 = sum(df.Is_Frozen_L2);
n_frozen_both = sum(df.Is_Frozen_Both);

fprintf('     Frozen Level 1: %d records (%.1f%%)\n', n_frozen_L1, 100*n_frozen_L1/n_total);
fprintf('     Frozen Level 2: %d records (%.1f%%)\n', n_frozen_L2, 100*n_frozen_L2/n_total);
fprintf('     Both frozen: %d records (%.1f%%)\n', n_frozen_both, 100*n_frozen_both/n_total);

% -------------------------------------------------------------------------
% 3.4.2 Detect suspicious zeros (Q=0 when levels are frozen)
% -------------------------------------------------------------------------
fprintf('   Detecting suspicious zeros...\n');

if ZERO_WITH_FROZEN_IS_FAILURE
    % Q = 0 AND both levels frozen = sensor failure (not real zero flow)
    df.Is_Suspicious_Zero = (df.Vazao == 0) & df.Is_Frozen_Both;
    
    % Also flag Q = 0 with frozen L1 only (less strict)
    % df.Is_Suspicious_Zero = df.Is_Suspicious_Zero | ((df.Vazao == 0) & df.Is_Frozen_L1);
end

n_suspicious_zero = sum(df.Is_Suspicious_Zero);
fprintf('     Suspicious zeros (Q=0 with frozen levels): %d records (%.1f%%)\n', ...
    n_suspicious_zero, 100*n_suspicious_zero/n_total);

% -------------------------------------------------------------------------
% 3.4.3 Mark all sensor failures
% -------------------------------------------------------------------------
% Combine all failure indicators
df.Sensor_Failure = df.Is_Frozen_Both | df.Is_Suspicious_Zero;

% Also mark as failure: Q=0 for extended periods when this is unusual
% (Detect consecutive zeros > 1 hour when typical flow > MIN_EXPECTED_FLOW)
zero_run_threshold = 12;  % 12 samples = 1 hour of consecutive zeros
in_zero_run = false;
zero_run_start = 0;

for k = 1:n_total
    if df.Vazao(k) == 0 && ~isnan(df.Vazao(k))
        if ~in_zero_run
            in_zero_run = true;
            zero_run_start = k;
        end
    else
        if in_zero_run
            run_length = k - zero_run_start;
            if run_length >= zero_run_threshold
                % Check if any of these have frozen levels
                frozen_in_run = sum(df.Is_Frozen_L1(zero_run_start:k-1) | df.Is_Frozen_L2(zero_run_start:k-1));
                if frozen_in_run > run_length * 0.5  % >50% frozen in this run
                    df.Sensor_Failure(zero_run_start:k-1) = true;
                    df.Is_Suspicious_Zero(zero_run_start:k-1) = true;
                end
            end
            in_zero_run = false;
        end
    end
end

n_sensor_failure = sum(df.Sensor_Failure);
fprintf('     Total sensor failures detected: %d records (%.1f%%)\n', ...
    n_sensor_failure, 100*n_sensor_failure/n_total);

% -------------------------------------------------------------------------
% 3.4.4 Replace sensor failures with NaN (to be filled later)
% -------------------------------------------------------------------------
fprintf('   Replacing sensor failures with NaN...\n');

% Store pre-correction values
df.Vazao_before_failure_correction = df.Vazao;

% Replace suspicious zeros and frozen values with NaN
df.Vazao(df.Sensor_Failure) = NaN;

% For levels, only replace if BOTH are frozen (complete SCADA failure)
% Keep individual frozen levels as they might still be valid
df.Nivel_1(df.Is_Frozen_Both) = NaN;
df.Nivel_2(df.Is_Frozen_Both) = NaN;

n_corrected_vazao = sum(isnan(df.Vazao)) - n_fail_vazao;
fprintf('     Additional outflow values marked as NaN: %d\n', n_corrected_vazao);

% -------------------------------------------------------------------------
% 3.4.5 Daily quality report
% -------------------------------------------------------------------------
fprintf('\n   Generating daily quality report...\n');

% Get unique days
df.DateOnly = dateshift(df.Tempo, 'start', 'day');
unique_days = unique(df.DateOnly);
n_days = length(unique_days);

% Initialize daily report
daily_report = table();
daily_report.Date = unique_days;
daily_report.N_Records = zeros(n_days, 1);
daily_report.N_Zeros = zeros(n_days, 1);
daily_report.Pct_Zeros = zeros(n_days, 1);
daily_report.N_Frozen = zeros(n_days, 1);
daily_report.Pct_Frozen = zeros(n_days, 1);
daily_report.N_Failures = zeros(n_days, 1);
daily_report.Pct_Failures = zeros(n_days, 1);
daily_report.Mean_Outflow = zeros(n_days, 1);
daily_report.Is_Problematic = false(n_days, 1);

for d = 1:n_days
    day_mask = df.DateOnly == unique_days(d);
    day_data = df(day_mask, :);
    
    daily_report.N_Records(d) = height(day_data);
    daily_report.N_Zeros(d) = sum(day_data.Vazao_before_failure_correction == 0);
    daily_report.Pct_Zeros(d) = 100 * daily_report.N_Zeros(d) / daily_report.N_Records(d);
    daily_report.N_Frozen(d) = sum(day_data.Is_Frozen_Both);
    daily_report.Pct_Frozen(d) = 100 * daily_report.N_Frozen(d) / daily_report.N_Records(d);
    daily_report.N_Failures(d) = sum(day_data.Sensor_Failure);
    daily_report.Pct_Failures(d) = 100 * daily_report.N_Failures(d) / daily_report.N_Records(d);
    daily_report.Mean_Outflow(d) = mean(day_data.Vazao_before_failure_correction, 'omitnan');
    
    % Flag problematic days
    daily_report.Is_Problematic(d) = daily_report.Pct_Zeros(d) > DAILY_ZERO_PCT_THRESHOLD | ...
                                      daily_report.Pct_Frozen(d) > 50 | ...
                                      daily_report.Pct_Failures(d) > 30;
end

% Display problematic days
problematic_days = daily_report(daily_report.Is_Problematic, :);
n_problematic = height(problematic_days);

fprintf('\n   PROBLEMATIC DAYS DETECTED: %d\n', n_problematic);
if n_problematic > 0
    fprintf('   %-12s | %8s | %8s | %8s | %10s\n', 'Date', 'Zeros(%)', 'Frozen(%)', 'Fail(%)', 'Mean Q');
    fprintf('   %s\n', repmat('-', 1, 60));
    for d = 1:min(n_problematic, 20)  % Show max 20 days
        fprintf('   %-12s | %7.1f%% | %7.1f%% | %7.1f%% | %9.1f\n', ...
            datestr(problematic_days.Date(d), 'dd-mmm-yyyy'), ...
            problematic_days.Pct_Zeros(d), ...
            problematic_days.Pct_Frozen(d), ...
            problematic_days.Pct_Failures(d), ...
            problematic_days.Mean_Outflow(d));
    end
    if n_problematic > 20
        fprintf('   ... and %d more problematic days\n', n_problematic - 20);
    end
end

% Save daily report
writetable(daily_report, 'daily_quality_report.csv');
fprintf('\n   Daily quality report saved: daily_quality_report.csv\n');

%% ====================================================================
% 3.5 FILL GAPS IN OUTFLOW DATA
% ====================================================================
fprintf('\n4. FILLING GAPS IN OUTFLOW DATA...\n');

% Update failure counts after sensor failure detection
n_fail_vazao_total = sum(isnan(df.Vazao));
fprintf('   Total outflow gaps to fill: %d (%.1f%%)\n', n_fail_vazao_total, 100*n_fail_vazao_total/n_total);

% Extract temporal information for outflow pattern
df.DayOfWeek_temp = weekday(df.Tempo);
df.Period_temp = hour(df.Tempo) * 12 + floor(minute(df.Tempo) / 5);

% Calculate outflow pattern (excluding sensor failures)
fprintf('   Calculating weekly outflow pattern...\n');
outflow_pattern = nan(7, 288);
outflow_pattern_std = nan(7, 288);
outflow_pattern_n = zeros(7, 288);

for day = 1:7
    for period = 0:287
        % Only use valid data (not sensor failures, not zeros during failures)
        mask = (df.DayOfWeek_temp == day) & ...
               (df.Period_temp == period) & ...
               ~isnan(df.Vazao) & ...
               (df.Vazao > 0) & ...  % Exclude zeros from pattern calculation
               ~df.Sensor_Failure;
        values = df.Vazao(mask);
        if length(values) >= 3
            outflow_pattern(day, period+1) = mean(values);
            outflow_pattern_std(day, period+1) = std(values);
            outflow_pattern_n(day, period+1) = length(values);
        end
    end
end

% Fill pattern gaps with other days average
for day = 1:7
    for period = 1:288
        if isnan(outflow_pattern(day, period))
            other_days = outflow_pattern([1:day-1, day+1:7], period);
            if any(~isnan(other_days))
                outflow_pattern(day, period) = mean(other_days, 'omitnan');
            end
        end
    end
end

% Fill remaining pattern gaps with overall mean
overall_outflow_mean = mean(df.Vazao(~df.Sensor_Failure & df.Vazao > 0), 'omitnan');
outflow_pattern(isnan(outflow_pattern)) = overall_outflow_mean;

fprintf('   Overall mean outflow (valid data): %.1f m³/h\n', overall_outflow_mean);

% Store original outflow with gaps
df.Vazao_with_gaps = df.Vazao;
df.Vazao_Fill_Method = repmat({''}, height(df), 1);

% Identify gaps in outflow
is_gap_outflow = isnan(df.Vazao);

gap_starts_out = [];
gap_ends_out = [];
in_gap_out = false;

for k = 1:n_total
    if is_gap_outflow(k) && ~in_gap_out
        gap_starts_out = [gap_starts_out; k];
        in_gap_out = true;
    elseif ~is_gap_outflow(k) && in_gap_out
        gap_ends_out = [gap_ends_out; k-1];
        in_gap_out = false;
    end
end
if in_gap_out
    gap_ends_out = [gap_ends_out; n_total];
end

n_gaps_outflow = length(gap_starts_out);
n_interp_out = 0;
n_pattern_out = 0;

fprintf('   Filling %d gaps in outflow...\n', n_gaps_outflow);

% Fill each gap
for g = 1:n_gaps_outflow
    idx_start = gap_starts_out(g);
    idx_end = gap_ends_out(g);
    gap_size = idx_end - idx_start + 1;
    
    % Boundary values (must be valid, not sensor failure)
    val_before = NaN;
    idx_before = idx_start - 1;
    while idx_before >= 1 && (isnan(df.Vazao(idx_before)) || df.Sensor_Failure(idx_before))
        idx_before = idx_before - 1;
    end
    if idx_before >= 1
        val_before = df.Vazao(idx_before);
    end
    
    val_after = NaN;
    idx_after = idx_end + 1;
    while idx_after <= n_total && (isnan(df.Vazao(idx_after)) || df.Sensor_Failure(idx_after))
        idx_after = idx_after + 1;
    end
    if idx_after <= n_total
        val_after = df.Vazao(idx_after);
    end
    
    % SHORT GAP: Linear interpolation (only if boundaries are valid)
    if gap_size <= MAX_INTERP_SAMPLES && ~isnan(val_before) && ~isnan(val_after)
        interp_values = linspace(val_before, val_after, gap_size + 2);
        df.Vazao(idx_start:idx_end) = interp_values(2:end-1);
        for k = idx_start:idx_end
            df.Vazao_Fill_Method{k} = 'interpolation';
        end
        n_interp_out = n_interp_out + gap_size;
        
    % LONG GAP or missing boundaries: Use weekly pattern with adjustment
    else
        % Get pattern values for gap
        pattern_values = zeros(gap_size, 1);
        for k = idx_start:idx_end
            day = df.DayOfWeek_temp(k);
            period = df.Period_temp(k) + 1;
            if ~isnan(day) && period >= 1 && period <= 288
                pattern_values(k - idx_start + 1) = outflow_pattern(day, period);
            else
                pattern_values(k - idx_start + 1) = overall_outflow_mean;
            end
        end
        
        % Adjust pattern to match boundaries
        if ~isnan(val_before) && ~isnan(val_after)
            % Both boundaries - linear blend of adjustment factors
            pattern_before = outflow_pattern(df.DayOfWeek_temp(idx_start), df.Period_temp(idx_start) + 1);
            pattern_after = outflow_pattern(df.DayOfWeek_temp(idx_end), df.Period_temp(idx_end) + 1);
            
            factor_before = val_before / max(pattern_before, 0.001);
            factor_after = val_after / max(pattern_after, 0.001);
            factors = linspace(factor_before, factor_after, gap_size);
            
            for k = 1:gap_size
                df.Vazao(idx_start + k - 1) = max(pattern_values(k) * factors(k), 0);
                df.Vazao_Fill_Method{idx_start + k - 1} = 'pattern_adjusted';
            end
            
        elseif ~isnan(val_before)
            % Only before boundary - decay toward pattern
            pattern_before = outflow_pattern(df.DayOfWeek_temp(idx_start), df.Period_temp(idx_start) + 1);
            factor_before = val_before / max(pattern_before, 0.001);
            decay_rate = 0.9;
            
            for k = 1:gap_size
                factor_k = 1.0 + (factor_before - 1.0) * (decay_rate ^ k);
                df.Vazao(idx_start + k - 1) = max(pattern_values(k) * factor_k, 0);
                df.Vazao_Fill_Method{idx_start + k - 1} = 'pattern_decay';
            end
            
        elseif ~isnan(val_after)
            % Only after boundary - grow toward pattern
            pattern_after = outflow_pattern(df.DayOfWeek_temp(idx_end), df.Period_temp(idx_end) + 1);
            factor_after = val_after / max(pattern_after, 0.001);
            decay_rate = 0.9;
            
            for k = 1:gap_size
                factor_k = 1.0 + (factor_after - 1.0) * (decay_rate ^ (gap_size - k + 1));
                df.Vazao(idx_start + k - 1) = max(pattern_values(k) * factor_k, 0);
                df.Vazao_Fill_Method{idx_start + k - 1} = 'pattern_decay';
            end
            
        else
            % No boundaries - use raw pattern
            for k = 1:gap_size
                df.Vazao(idx_start + k - 1) = max(pattern_values(k), 0);
                df.Vazao_Fill_Method{idx_start + k - 1} = 'pattern_raw';
            end
        end
        n_pattern_out = n_pattern_out + gap_size;
    end
end

% Final check for remaining NaNs in outflow
remaining_out = sum(isnan(df.Vazao));
if remaining_out > 0
    df.Vazao(isnan(df.Vazao)) = overall_outflow_mean;
    fprintf('   Remaining NaNs filled with mean: %d\n', remaining_out);
end

fprintf('   Outflow gap filling complete:\n');
fprintf('     Interpolated: %d values\n', n_interp_out);
fprintf('     Pattern-filled: %d values\n', n_pattern_out);

% Clean up temporary variables
df.DayOfWeek_temp = [];
df.Period_temp = [];

%% ====================================================================
% 3.6 FILL GAPS IN LEVEL DATA
% ====================================================================
fprintf('\n5. FILLING GAPS IN LEVEL DATA...\n');

% Fill Level 1 gaps with interpolation
df.Nivel_1_filled = df.Nivel_1;
n1_nan_idx = find(isnan(df.Nivel_1_filled));

if ~isempty(n1_nan_idx)
    valid_idx = find(~isnan(df.Nivel_1_filled));
    if length(valid_idx) >= 2
        interp_result = interp1(valid_idx, df.Nivel_1_filled(valid_idx), ...
            1:height(df), 'linear', 'extrap');
        df.Nivel_1_filled = interp_result(:);
        df.Nivel_1_filled = max(df.Nivel_1_filled, 0);
        df.Nivel_1_filled = min(df.Nivel_1_filled, LEVEL_1_MAX);
    end
end

% Fill Level 2 gaps with interpolation
df.Nivel_2_filled = df.Nivel_2;
n2_nan_idx = find(isnan(df.Nivel_2_filled));

if ~isempty(n2_nan_idx)
    valid_idx = find(~isnan(df.Nivel_2_filled));
    if length(valid_idx) >= 2
        interp_result = interp1(valid_idx, df.Nivel_2_filled(valid_idx), ...
            1:height(df), 'linear', 'extrap');
        df.Nivel_2_filled = interp_result(:);
        df.Nivel_2_filled = max(df.Nivel_2_filled, 0);
    end
end

fprintf('   Level 1: %d NaN -> %d valid\n', length(n1_nan_idx), sum(~isnan(df.Nivel_1_filled)));
fprintf('   Level 2: %d NaN -> %d valid\n', length(n2_nan_idx), sum(~isnan(df.Nivel_2_filled)));

% Use filled levels for mass balance
df.Nivel_1 = df.Nivel_1_filled(:);
df.Nivel_2 = df.Nivel_2_filled(:);

%% ====================================================================
% 4. MASS BALANCE CALCULATION (Quattrociocchi et al., 2023)
% ====================================================================
fprintf('\n6. MASS BALANCE CALCULATION...\n');

% Calculate total volume
df.Vol_Total = AREA_01 .* min(df.Nivel_1, CONNECTION_LEVEL) + ...
               AREA_02 .* df.Nivel_2;

% Calculate inflow: Q_in = Q_out + dV/dt
dV = [0; diff(df.Vol_Total)];  % m³
dt_h = DT;                      % hours
df.Q_in_raw = df.Vazao + (dV / dt_h);  % m³/h

% Store raw inflow
n_raw_valid = sum(~isnan(df.Q_in_raw) & isfinite(df.Q_in_raw));
fprintf('   Raw inflow calculated: %d valid values (%.1f%%)\n', ...
    n_raw_valid, 100*n_raw_valid/n_total);

%% ====================================================================
% 5. OUTLIER DETECTION (MAD - Median Absolute Deviation)
% ====================================================================
fprintf('\n7. OUTLIER DETECTION (MAD)...\n');

% Calculate MAD threshold
Q_median = median(df.Q_in_raw, 'omitnan');
Q_mad = median(abs(df.Q_in_raw - Q_median), 'omitnan');

lower_bound = Q_median - MAD_THRESHOLD * 1.4826 * Q_mad;
upper_bound = Q_median + MAD_THRESHOLD * 1.4826 * Q_mad;

is_outlier = (df.Q_in_raw < lower_bound) | (df.Q_in_raw > upper_bound);
n_outliers = sum(is_outlier);

fprintf('   MAD threshold: %.2f * 1.4826 * %.2f = %.2f\n', MAD_THRESHOLD, Q_mad, MAD_THRESHOLD * 1.4826 * Q_mad);
fprintf('   Valid range: [%.2f, %.2f] m³/h\n', lower_bound, upper_bound);
fprintf('   Outliers detected: %d (%.1f%%)\n', n_outliers, 100*n_outliers/n_total);

% Replace outliers with NaN
df.Q_in_clean = df.Q_in_raw;
df.Q_in_clean(is_outlier) = NaN;

%% ====================================================================
% 6. APPLY PHYSICAL CONSTRAINTS
% ====================================================================
fprintf('\n8. APPLYING PHYSICAL CONSTRAINTS...\n');

% Inflow must be non-negative
n_negative = sum(df.Q_in_clean < 0);
df.Q_in_clean(df.Q_in_clean < 0) = 0;
fprintf('   Negative values replaced with 0: %d\n', n_negative);

%% ====================================================================
% 7. SMOOTHING (Moving Average - Quattrociocchi et al., 2023)
% ====================================================================
fprintf('\n9. SMOOTHING (Moving Average)...\n');

df.Q_in_smooth = movmedian(df.Q_in_clean, SMOOTHING_WINDOW, 'omitnan');

fprintf('   Moving median filter applied (window = %d)\n', SMOOTHING_WINDOW);

%% ====================================================================
% 8. WEEKLY PATTERN CALCULATION
% ====================================================================
fprintf('\n10. CALCULATING WEEKLY PATTERNS...\n');

% Extract temporal information
df.DayOfWeek = weekday(df.Tempo);  % 1=Sun, 2=Mon, ..., 7=Sat
df.Period = hour(df.Tempo) * 12 + floor(minute(df.Tempo) / 5);  % 0-287

day_names = {'Sunday', 'Monday', 'Tuesday', 'Wednesday', 'Thursday', 'Friday', 'Saturday'};

% Calculate patterns
pattern_mean = nan(7, 288);
pattern_std = nan(7, 288);
pattern_p10 = nan(7, 288);
pattern_p90 = nan(7, 288);
pattern_n = zeros(7, 288);

for day = 1:7
    for period = 0:287
        mask = (df.DayOfWeek == day) & (df.Period == period) & ~isnan(df.Q_in_smooth);
        values = df.Q_in_smooth(mask);
        
        if length(values) >= 3
            pattern_mean(day, period+1) = mean(values);
            pattern_std(day, period+1) = std(values);
            pattern_p10(day, period+1) = prctile(values, 10);
            pattern_p90(day, period+1) = prctile(values, 90);
            pattern_n(day, period+1) = length(values);
        end
    end
end

% Fill pattern gaps
for day = 1:7
    for period = 1:288
        if isnan(pattern_mean(day, period))
            other_days = pattern_mean([1:day-1, day+1:7], period);
            if any(~isnan(other_days))
                pattern_mean(day, period) = mean(other_days, 'omitnan');
                pattern_std(day, period) = mean(pattern_std([1:day-1, day+1:7], period), 'omitnan');
                pattern_p10(day, period) = mean(pattern_p10([1:day-1, day+1:7], period), 'omitnan');
                pattern_p90(day, period) = mean(pattern_p90([1:day-1, day+1:7], period), 'omitnan');
            end
        end
    end
end

% Fill remaining gaps with overall mean
overall_mean = mean(df.Q_in_smooth, 'omitnan');
pattern_mean(isnan(pattern_mean)) = overall_mean;
pattern_std(isnan(pattern_std)) = std(df.Q_in_smooth, 'omitnan');
pattern_p10(isnan(pattern_p10)) = prctile(df.Q_in_smooth, 10);
pattern_p90(isnan(pattern_p90)) = prctile(df.Q_in_smooth, 90);

fprintf('   Weekly patterns calculated for 7 days x 288 periods\n');

%% ====================================================================
% 9. GAP FILLING FOR INFLOW
% ====================================================================
fprintf('\n11. GAP FILLING FOR INFLOW...\n');

df.Q_in_final = df.Q_in_smooth;
df.Fill_Method = repmat({''}, n_total, 1);

% Identify gaps
is_gap = isnan(df.Q_in_final);
gap_starts = [];
gap_ends = [];
in_gap = false;

for k = 1:n_total
    if is_gap(k) && ~in_gap
        gap_starts = [gap_starts; k];
        in_gap = true;
    elseif ~is_gap(k) && in_gap
        gap_ends = [gap_ends; k-1];
        in_gap = false;
    end
end
if in_gap
    gap_ends = [gap_ends; n_total];
end

n_gaps = length(gap_starts);
n_interp = 0;
n_pattern = 0;

fprintf('   Total gaps in inflow: %d\n', n_gaps);

% Fill each gap
for g = 1:n_gaps
    idx_start = gap_starts(g);
    idx_end = gap_ends(g);
    gap_size = idx_end - idx_start + 1;
    
    % Find boundary values
    if idx_start > 1
        val_before = df.Q_in_final(idx_start - 1);
    else
        val_before = NaN;
    end
    
    if idx_end < n_total
        val_after = df.Q_in_final(idx_end + 1);
    else
        val_after = NaN;
    end
    
    % SHORT GAP: Linear interpolation
    if gap_size <= MAX_INTERP_SAMPLES && ~isnan(val_before) && ~isnan(val_after)
        interp_values = linspace(val_before, val_after, gap_size + 2);
        df.Q_in_final(idx_start:idx_end) = interp_values(2:end-1);
        for k = idx_start:idx_end
            df.Fill_Method{k} = 'interpolation';
        end
        n_interp = n_interp + gap_size;
        
    % LONG GAP: Adjusted weekly pattern
    else
        pattern_values = zeros(gap_size, 1);
        for k = idx_start:idx_end
            day = df.DayOfWeek(k);
            period = df.Period(k) + 1;
            if ~isnan(day) && period >= 1 && period <= 288
                pattern_values(k - idx_start + 1) = pattern_mean(day, period);
            else
                pattern_values(k - idx_start + 1) = overall_mean;
            end
        end
        
        if ~isnan(val_before) && ~isnan(val_after)
            pattern_before = pattern_mean(df.DayOfWeek(idx_start), df.Period(idx_start) + 1);
            pattern_after = pattern_mean(df.DayOfWeek(idx_end), df.Period(idx_end) + 1);
            factor_before = val_before / max(pattern_before, 0.001);
            factor_after = val_after / max(pattern_after, 0.001);
            factors = linspace(factor_before, factor_after, gap_size);
            
            for k = 1:gap_size
                df.Q_in_final(idx_start + k - 1) = max(pattern_values(k) * factors(k), 0);
                df.Fill_Method{idx_start + k - 1} = 'pattern_adjusted';
            end
        elseif ~isnan(val_before)
            pattern_before = pattern_mean(df.DayOfWeek(idx_start), df.Period(idx_start) + 1);
            factor_before = val_before / max(pattern_before, 0.001);
            decay_rate = 0.9;
            for k = 1:gap_size
                factor_k = 1.0 + (factor_before - 1.0) * (decay_rate ^ k);
                df.Q_in_final(idx_start + k - 1) = max(pattern_values(k) * factor_k, 0);
                df.Fill_Method{idx_start + k - 1} = 'pattern_decay_before';
            end
        elseif ~isnan(val_after)
            pattern_after = pattern_mean(df.DayOfWeek(idx_end), df.Period(idx_end) + 1);
            factor_after = val_after / max(pattern_after, 0.001);
            decay_rate = 0.9;
            for k = 1:gap_size
                factor_k = 1.0 + (factor_after - 1.0) * (decay_rate ^ (gap_size - k + 1));
                df.Q_in_final(idx_start + k - 1) = max(pattern_values(k) * factor_k, 0);
                df.Fill_Method{idx_start + k - 1} = 'pattern_decay_after';
            end
        else
            for k = 1:gap_size
                df.Q_in_final(idx_start + k - 1) = max(pattern_values(k), 0);
                df.Fill_Method{idx_start + k - 1} = 'pattern_raw';
            end
        end
        n_pattern = n_pattern + gap_size;
    end
end

% Final cleanup
remaining_nan = sum(isnan(df.Q_in_final));
if remaining_nan > 0
    df.Q_in_final(isnan(df.Q_in_final)) = overall_mean;
    fprintf('   Remaining NaNs filled with mean: %d\n', remaining_nan);
end

fprintf('   Inflow gap filling complete:\n');
fprintf('     Interpolated: %d values\n', n_interp);
fprintf('     Pattern-filled: %d values\n', n_pattern);

%% ====================================================================
% 10. VALIDATION
% ====================================================================
fprintf('\n12. VALIDATION...\n');

mean_inflow = mean(df.Q_in_final, 'omitnan');
mean_outflow = mean(df.Vazao, 'omitnan');

fprintf('   Mean inflow: %.2f m³/h\n', mean_inflow);
fprintf('   Mean outflow: %.2f m³/h\n', mean_outflow);
fprintf('   Ratio (In/Out): %.2f\n', mean_inflow / mean_outflow);

%% ====================================================================
% 11. SAVE RESULTS
% ====================================================================
fprintf('\n13. SAVING RESULTS...\n');

% Count fill methods
method_counts = struct();
method_counts.original = sum(cellfun(@isempty, df.Fill_Method));
method_counts.interpolation = sum(strcmp(df.Fill_Method, 'interpolation'));
method_counts.pattern_adjusted = sum(strcmp(df.Fill_Method, 'pattern_adjusted'));
method_counts.pattern_decay_before = sum(strcmp(df.Fill_Method, 'pattern_decay_before'));
method_counts.pattern_decay_after = sum(strcmp(df.Fill_Method, 'pattern_decay_after'));
method_counts.pattern_raw = sum(strcmp(df.Fill_Method, 'pattern_raw'));
method_counts.overall_mean = sum(strcmp(df.Fill_Method, 'overall_mean'));

% Export processed data
df_export = table(df.Tempo, df.Vazao_orig, df.Vazao_with_gaps, df.Vazao, df.Vazao_Fill_Method, ...
    df.Nivel_1_orig, df.Nivel_2_orig, df.Nivel_1, df.Nivel_2, df.Vol_Total, ...
    df.Q_in_raw, df.Q_in_clean, df.Q_in_smooth, df.Q_in_final, ...
    df.DayOfWeek, df.Period, df.Fill_Method, ...
    df.Is_Frozen_Both, df.Is_Suspicious_Zero, df.Sensor_Failure, ...
    'VariableNames', {'Timestamp', 'Outflow_orig_m3h', 'Outflow_with_gaps_m3h', 'Outflow_filled_m3h', 'Outflow_Fill_Method', ...
    'Level1_orig_m', 'Level2_orig_m', 'Level1_filled_m', 'Level2_filled_m', 'Volume_m3', ...
    'Inflow_raw_m3h', 'Inflow_clean_m3h', 'Inflow_smooth_m3h', 'Inflow_final_m3h', ...
    'DayOfWeek', 'Period', 'Inflow_Fill_Method', ...
    'Is_Frozen', 'Is_Suspicious_Zero', 'Sensor_Failure'});

writetable(df_export, 'inflow_estimation_results.csv');
fprintf('   CSV saved: inflow_estimation_results.csv\n');

try
    writetable(df_export, 'inflow_estimation_results.xlsx');
    fprintf('   Excel saved: inflow_estimation_results.xlsx\n');
catch
    fprintf('   Warning: Could not save .xlsx file\n');
end

% Export weekly patterns
hours = (0:287) * 5 / 60;
pattern_table = table();
for day = 1:7
    temp = table(hours', repmat(day_names(day), 288, 1), ...
        pattern_mean(day,:)', pattern_std(day,:)', ...
        pattern_p10(day,:)', pattern_p90(day,:)', pattern_n(day,:)', ...
        'VariableNames', {'Hour', 'DayOfWeek', 'Mean_m3h', 'Std_m3h', 'P10_m3h', 'P90_m3h', 'N_samples'});
    pattern_table = [pattern_table; temp];
end
writetable(pattern_table, 'weekly_inflow_patterns.csv');
fprintf('   Weekly patterns saved: weekly_inflow_patterns.csv\n');

% Export outflow patterns
outflow_pattern_table = table();
for day = 1:7
    temp = table(hours', repmat(day_names(day), 288, 1), ...
        outflow_pattern(day,:)', ...
        'VariableNames', {'Hour', 'DayOfWeek', 'Mean_m3h'});
    outflow_pattern_table = [outflow_pattern_table; temp];
end
writetable(outflow_pattern_table, 'weekly_outflow_patterns.csv');
fprintf('   Outflow patterns saved: weekly_outflow_patterns.csv\n');

% Export gap statistics
if ~isempty(gap_starts)
    gap_sizes = gap_ends - gap_starts + 1;
    gap_stats = table(gap_starts, gap_ends, gap_sizes, ...
        'VariableNames', {'Gap_Start_Index', 'Gap_End_Index', 'Gap_Size'});
    writetable(gap_stats, 'gap_statistics_inflow.csv');
    fprintf('   Inflow gap statistics saved: gap_statistics_inflow.csv\n');
end

%% ====================================================================
% 12. GENERATE FIGURES
% ====================================================================
fprintf('\n14. GENERATING FIGURES...\n');

colors = lines(7);

% Figure 1: Weekly patterns
f1 = figure('Position', [50, 50, 1400, 900], 'Color', 'w');

for day = 1:7
    subplot(3, 3, day);
    x = hours;
    y = pattern_mean(day, :);
    y_low = pattern_p10(day, :);
    y_high = pattern_p90(day, :);
    
    fill([x, fliplr(x)], [y_low, fliplr(y_high)], colors(day,:), ...
        'FaceAlpha', 0.3, 'EdgeColor', 'none');
    hold on;
    plot(x, y, 'Color', colors(day,:), 'LineWidth', 2);
    
    xlabel('Hour of day');
    ylabel('Inflow (m³/h)');
    title(day_names{day});
    xlim([0 24]); grid on;
end

subplot(3, 3, 8);
hold on;
for day = 1:7
    plot(hours, pattern_mean(day,:), 'Color', colors(day,:), 'LineWidth', 1.5, ...
        'DisplayName', day_names{day});
end
xlabel('Hour of day'); ylabel('Inflow (m³/h)');
title('All Days Comparison');
xlim([0 24]); grid on;
legend('Location', 'eastoutside', 'FontSize', 7);

subplot(3, 3, 9);
axis off;
text(0.1, 0.9, 'Weekly Inflow Patterns', 'FontSize', 14, 'FontWeight', 'bold');
text(0.1, 0.7, sprintf('Data period: %s to %s', ...
    datestr(min(df.Tempo), 'yyyy-mm-dd'), datestr(max(df.Tempo), 'yyyy-mm-dd')), 'FontSize', 10);
text(0.1, 0.5, sprintf('Mean inflow: %.1f m³/h', mean_inflow), 'FontSize', 10);
text(0.1, 0.3, sprintf('Mean outflow: %.1f m³/h', mean_outflow), 'FontSize', 10);
text(0.1, 0.1, 'Shaded area: 10th-90th percentile', 'FontSize', 10);

saveas(f1, 'figure_weekly_patterns.png');
fprintf('   Figure 1 saved: figure_weekly_patterns.png\n');

% Figure 2: Sensor failure detection
f2 = figure('Position', [50, 50, 1600, 900], 'Color', 'w');

subplot(3,1,1);
plot(df.Tempo, df.Vazao_orig, 'b-', 'LineWidth', 0.5);
hold on;
scatter(df.Tempo(df.Sensor_Failure), df.Vazao_orig(df.Sensor_Failure), 10, 'r', 'filled');
ylabel('Outflow (m³/h)');
title('Original Outflow with Detected Sensor Failures (red)');
legend({'Original', 'Sensor Failure'}, 'Location', 'best');
grid on;

subplot(3,1,2);
plot(df.Tempo, df.Vazao, 'Color', [0.2 0.6 0.2], 'LineWidth', 0.5);
ylabel('Outflow (m³/h)');
title('Corrected Outflow (after gap filling)');
grid on;

subplot(3,1,3);
yyaxis left;
plot(df.Tempo, df.Nivel_1_orig, 'b-', 'LineWidth', 0.5);
ylabel('Level 1 (m)');
yyaxis right;
area(df.Tempo, double(df.Is_Frozen_Both), 'FaceColor', [1 0.8 0.8], 'EdgeColor', 'none', 'FaceAlpha', 0.5);
ylabel('Frozen (1=yes)');
title('Level 1 and Frozen Periods');
grid on;

sgtitle('Sensor Failure Detection (V7)', 'FontSize', 14, 'FontWeight', 'bold');
saveas(f2, 'figure_sensor_failure_detection.png');
fprintf('   Figure 2 saved: figure_sensor_failure_detection.png\n');

% Figure 3: Daily quality summary
f3 = figure('Position', [50, 50, 1400, 600], 'Color', 'w');

subplot(2,2,1);
bar(daily_report.Date, daily_report.Pct_Zeros, 'FaceColor', [0.8 0.3 0.3]);
ylabel('Zero readings (%)');
title('Daily Percentage of Zero Outflow');
ylim([0 100]);
grid on;

subplot(2,2,2);
bar(daily_report.Date, daily_report.Pct_Frozen, 'FaceColor', [0.3 0.3 0.8]);
ylabel('Frozen readings (%)');
title('Daily Percentage of Frozen Levels');
ylim([0 100]);
grid on;

subplot(2,2,3);
bar(daily_report.Date, daily_report.Mean_Outflow, 'FaceColor', [0.3 0.7 0.3]);
ylabel('Mean outflow (m³/h)');
title('Daily Mean Outflow');
grid on;

subplot(2,2,4);
scatter(daily_report.Pct_Zeros, daily_report.Pct_Frozen, 50, ...
    daily_report.Is_Problematic, 'filled');
xlabel('Zero readings (%)');
ylabel('Frozen readings (%)');
title('Zero vs Frozen (colored by problematic)');
colormap([0.3 0.7 0.3; 0.8 0.3 0.3]);
grid on;

sgtitle('Daily Data Quality Report', 'FontSize', 14, 'FontWeight', 'bold');
saveas(f3, 'figure_daily_quality.png');
fprintf('   Figure 3 saved: figure_daily_quality.png\n');

% Figure 4: Complete overview
f4 = figure('Position', [50, 50, 1600, 900], 'Color', 'w');

idx_week = 1:min(7*288, height(df));

subplot(3,1,1);
plot(df.Tempo(idx_week), df.Q_in_final(idx_week), 'Color', [0.2 0.7 0.2], 'LineWidth', 0.5);
ylabel('Inflow (m³/h)');
title('Inflow (Filled)');
grid on;

subplot(3,1,2);
plot(df.Tempo(idx_week), df.Vazao(idx_week), 'Color', [0.2 0.5 0.8], 'LineWidth', 0.5);
ylabel('Outflow (m³/h)');
title('Outflow (Filled)');
grid on;

subplot(3,1,3);
yyaxis left;
plot(df.Tempo(idx_week), df.Nivel_1(idx_week), 'b-', 'LineWidth', 0.5);
ylabel('Level 1 (m)');
yyaxis right;
plot(df.Tempo(idx_week), df.Nivel_2(idx_week), 'r-', 'LineWidth', 0.5);
ylabel('Level 2 (m)');
title('Tank Levels');
grid on;
legend({'Level 1', 'Level 2'}, 'Location', 'best');

sgtitle('Complete Dataset Overview (First Week)', 'FontSize', 14, 'FontWeight', 'bold');
saveas(f4, 'figure_complete_overview.png');
fprintf('   Figure 4 saved: figure_complete_overview.png\n');

%% ====================================================================
% SUMMARY
% ====================================================================
fprintf('\n======================================================================\n');
fprintf('SUMMARY\n');
fprintf('======================================================================\n');
fprintf('Records processed: %d\n', height(df));
fprintf('Period: %s to %s\n', datestr(min(df.Tempo)), datestr(max(df.Tempo)));

fprintf('\nSensor Failure Detection (V7):\n');
fprintf('   Frozen levels detected: %d (%.1f%%)\n', n_frozen_both, 100*n_frozen_both/n_total);
fprintf('   Suspicious zeros detected: %d (%.1f%%)\n', n_suspicious_zero, 100*n_suspicious_zero/n_total);
fprintf('   Total sensor failures: %d (%.1f%%)\n', n_sensor_failure, 100*n_sensor_failure/n_total);
fprintf('   Problematic days: %d\n', n_problematic);

fprintf('\nOutflow Gap Filling:\n');
fprintf('   Total gaps: %d\n', n_gaps_outflow);
fprintf('   Interpolated: %d values\n', n_interp_out);
fprintf('   Pattern-filled: %d values\n', n_pattern_out);

fprintf('\nInflow Gap Filling:\n');
fprintf('   Total gaps: %d\n', n_gaps);
fprintf('   Interpolated: %d values\n', n_interp);
fprintf('   Pattern-filled: %d values\n', n_pattern);

fprintf('\nFinal Statistics:\n');
fprintf('   Mean inflow: %.2f m³/h\n', mean_inflow);
fprintf('   Mean outflow: %.2f m³/h\n', mean_outflow);
fprintf('   Inflow/Outflow ratio: %.2f\n', mean_inflow / mean_outflow);

fprintf('\nOutput Files:\n');
fprintf('   - inflow_estimation_results.csv\n');
fprintf('   - inflow_estimation_results.xlsx\n');
fprintf('   - daily_quality_report.csv\n');
fprintf('   - weekly_inflow_patterns.csv\n');
fprintf('   - weekly_outflow_patterns.csv\n');
fprintf('   - gap_statistics_inflow.csv\n');
fprintf('   - figure_weekly_patterns.png\n');
fprintf('   - figure_sensor_failure_detection.png\n');
fprintf('   - figure_daily_quality.png\n');
fprintf('   - figure_complete_overview.png\n');
fprintf('======================================================================\n');