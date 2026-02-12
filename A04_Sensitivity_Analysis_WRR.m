%% ========================================================================
%  MULTI-SCENARIO SENSITIVITY ANALYSIS
%  Evaluates robustness of optimized rules to parametric variations
%  Scenarios: Daily Max, Daily Average, Weekly, Monthly
%  
%  Compatible with Validacao_WRR_Completo.m input files
%  ========================================================================
clear all; close all; clc;

%% 1. INITIAL CONFIGURATION
fprintf('========================================================================\n');
fprintf('MULTI-SCENARIO SENSITIVITY ANALYSIS\n');
fprintf('========================================================================\n\n');

% --- INPUT FILES (same as Validacao_WRR_Completo.m) ---
DATA_FILE = 'inflow_estimation_results_2022.csv';

RULES_FILES = {
    'otimizacao_4periodos_diario_max.csv',
    'otimizacao_4periodos_diario_medio.csv',
    'otimizacao_4periodos_semanal.csv',
    'otimizacao_4periodos_mensal.csv'
};

% Scenario names and identifiers
scenarios = {'daily_max', 'daily_avg', 'weekly', 'monthly'};
scenario_names = {'Daily Max', 'Daily Avg', 'Weekly', 'Monthly'};
n_scenarios = length(scenarios);

% Parameters for sensitivity analysis
analysis_params = {
    'level_on_off',   'ON/OFF Levels';
    'pump_flow',      'Pump Flow Rate';
    'efficiency',     'System Efficiency';
    'tariff',         'Energy Tariff';
    'inflow',         'Inflow Rate';
    'initial_volume', 'Initial Volume'
};
n_params = size(analysis_params, 1);

% Percentage variations
variations = [-20, -15, -10, -5, 0, 5, 10, 15, 20];
n_var = length(variations);
idx_base = find(variations == 0);

% Colors for visualization
scenario_colors = {'r', 'b', 'g', 'm'};
param_colors = lines(n_params);

% Use reduced dataset for sensitivity (30 days)
USE_REDUCED_DATA = true;
N_DAYS_ANALYSIS = 30;

%% 2. LOAD DATA AND RULES
fprintf('Loading data and rules...\n');

% Load inflow data
if ~isfile(DATA_FILE)
    error('Data file %s not found!', DATA_FILE);
end

try
    data = readtable(DATA_FILE, 'Delimiter', ',');
catch
    data = readtable(DATA_FILE, 'Delimiter', ';', 'DecimalSeparator', ',');
end

% Identify columns (compatible with multiple formats)
if ismember('Timestamp', data.Properties.VariableNames)
    col_time = 'Timestamp';
elseif ismember('Tempo', data.Properties.VariableNames)
    col_time = 'Tempo';
else
    col_time = data.Properties.VariableNames{1};
end

if ismember('Inflow_final_m3h', data.Properties.VariableNames)
    col_inflow = 'Inflow_final_m3h';
    col_outflow = 'Outflow_filled_m3h';
elseif ismember('Q_in_final', data.Properties.VariableNames)
    col_inflow = 'Q_in_final';
    col_outflow = 'Vazao';
else
    col_inflow = 'Q_entrada_reconciliada';
    col_outflow = 'Q_saida_reconciliada';
end

% Extract data
Q_inflow_m3h = data.(col_inflow);
if iscell(Q_inflow_m3h)
    Q_inflow_m3h = str2double(strrep(string(Q_inflow_m3h), ',', '.'));
end
Q_inflow_m3h(isnan(Q_inflow_m3h)) = 0;

dt_minutes = 5;
n_data_total = length(Q_inflow_m3h);

% Use reduced dataset for faster analysis
if USE_REDUCED_DATA
    n_data_sens = min(n_data_total, N_DAYS_ANALYSIS * 24 * 60 / dt_minutes);
    Q_inflow_base = Q_inflow_m3h(1:n_data_sens) / 3600;  % Convert to m3/s
else
    n_data_sens = n_data_total;
    Q_inflow_base = Q_inflow_m3h / 3600;
end

fprintf('   Using %d records (%.1f days) for analysis\n', ...
    n_data_sens, n_data_sens * dt_minutes / (60*24));

% Load optimization rules
rules = cell(n_scenarios, 1);
rules_valid = true(n_scenarios, 1);

for c = 1:n_scenarios
    if isfile(RULES_FILES{c})
        rules{c} = readtable(RULES_FILES{c});
        fprintf('   [OK] %s loaded\n', scenario_names{c});
    else
        fprintf('   [--] %s not found\n', scenario_names{c});
        rules_valid(c) = false;
    end
end

%% 3. SYSTEM BASE PARAMETERS
fprintf('\nConfiguring system parameters...\n');

% Pipe parameters
L = 3750;           % Pipe length (m)
D = 0.6;            % Pipe diameter (m)
f = 0.02;           % Friction factor
g = 9.81;           % Gravity (m/s2)
gamma = 9810;       % Specific weight of water (N/m3)
elevation = 73.5;   % Static head (m)

% Pump efficiency
efficiency_base = 0.85;

% Reservoir geometry
Area_level1 = 22.67;     % Area below transition (m2)
Area_level2 = 1724;      % Area above transition (m2)
level_transition = 3.0;   % Transition level (m)
volume_max_total = Area_level1 * level_transition + Area_level2 * 3.0;

% Operating levels
level_initial = 5.0;
level_max = 6.0;
level_min = 0.0;
volume_initial_base = volume_max_total * 0.8;

% Tariffs
tariff_normal_base = 0.67;   % Off-peak (R$/kWh)
tariff_peak_base = 1.87;     % Peak (R$/kWh)
peak_start = 18;             % Peak start hour
peak_end = 22;               % Peak end hour

% Pre-calculations
A_pipe = pi * (D/2)^2;
coef_hf = f * (L/D) / (2*g);

fprintf('   System configured successfully\n\n');

%% 4. SENSITIVITY ANALYSIS BY PARAMETER
fprintf('========================================================================\n');
fprintf('RUNNING SENSITIVITY ANALYSIS\n');
fprintf('========================================================================\n\n');

% Results structure
sens_results = struct();

for p = 1:n_params
    param_id = analysis_params{p, 1};
    param_name = analysis_params{p, 2};
    
    fprintf('Analyzing: %s\n', param_name);
    
    % Results matrices [variation x scenario]
    costs_sens = zeros(n_var, n_scenarios);
    overflows_sens = zeros(n_var, n_scenarios);
    starts_sens = zeros(n_var, n_scenarios);
    levels_sens = zeros(n_var, n_scenarios);
    deficits_sens = zeros(n_var, n_scenarios);
    
    for v = 1:n_var
        factor = 1 + variations(v)/100;
        
        for c = 1:n_scenarios
            if ~rules_valid(c)
                continue;
            end
            
            % Apply variation according to parameter
            switch param_id
                case 'level_on_off'
                    factor_level = factor;
                    factor_flow = 1.0;
                    efficiency_var = efficiency_base;
                    tariff_normal_var = tariff_normal_base;
                    tariff_peak_var = tariff_peak_base;
                    Q_inflow_var = Q_inflow_base;
                    volume_init_var = volume_initial_base;
                    
                case 'pump_flow'
                    factor_level = 1.0;
                    factor_flow = factor;
                    efficiency_var = efficiency_base;
                    tariff_normal_var = tariff_normal_base;
                    tariff_peak_var = tariff_peak_base;
                    Q_inflow_var = Q_inflow_base;
                    volume_init_var = volume_initial_base;
                    
                case 'efficiency'
                    factor_level = 1.0;
                    factor_flow = 1.0;
                    efficiency_var = efficiency_base * factor;
                    efficiency_var = min(max(efficiency_var, 0.5), 0.95);
                    tariff_normal_var = tariff_normal_base;
                    tariff_peak_var = tariff_peak_base;
                    Q_inflow_var = Q_inflow_base;
                    volume_init_var = volume_initial_base;
                    
                case 'tariff'
                    factor_level = 1.0;
                    factor_flow = 1.0;
                    efficiency_var = efficiency_base;
                    tariff_normal_var = tariff_normal_base * factor;
                    tariff_peak_var = tariff_peak_base * factor;
                    Q_inflow_var = Q_inflow_base;
                    volume_init_var = volume_initial_base;
                    
                case 'inflow'
                    factor_level = 1.0;
                    factor_flow = 1.0;
                    efficiency_var = efficiency_base;
                    tariff_normal_var = tariff_normal_base;
                    tariff_peak_var = tariff_peak_base;
                    Q_inflow_var = Q_inflow_base * factor;
                    volume_init_var = volume_initial_base;
                    
                case 'initial_volume'
                    factor_level = 1.0;
                    factor_flow = 1.0;
                    efficiency_var = efficiency_base;
                    tariff_normal_var = tariff_normal_base;
                    tariff_peak_var = tariff_peak_base;
                    Q_inflow_var = Q_inflow_base;
                    volume_init_var = volume_initial_base * factor;
                    volume_init_var = min(max(volume_init_var, 0), volume_max_total);
                    
                otherwise
                    error('Unrecognized parameter: %s', param_id);
            end
            
            % Run simulation
            [cost, overflow, starts, level_avg, deficit] = simulate_scenario(...
                Q_inflow_var, rules{c}, volume_init_var, volume_max_total, ...
                efficiency_var, tariff_normal_var, tariff_peak_var, ...
                Area_level1, Area_level2, level_transition, dt_minutes, ...
                A_pipe, coef_hf, gamma, elevation, peak_start, peak_end, ...
                factor_level, factor_flow);
            
            costs_sens(v, c) = cost;
            overflows_sens(v, c) = overflow;
            starts_sens(v, c) = starts;
            levels_sens(v, c) = level_avg;
            deficits_sens(v, c) = deficit;
        end
        
        fprintf('   Variation %+d%%: OK\n', variations(v));
    end
    
    % Store results
    sens_results(p).parameter = param_name;
    sens_results(p).param_id = param_id;
    sens_results(p).costs = costs_sens;
    sens_results(p).overflows = overflows_sens;
    sens_results(p).starts = starts_sens;
    sens_results(p).levels = levels_sens;
    sens_results(p).deficits = deficits_sens;
    
    fprintf('\n');
end

%% 5. ELASTICITY ANALYSIS
fprintf('========================================================================\n');
fprintf('ELASTICITY ANALYSIS\n');
fprintf('========================================================================\n\n');

% Elasticity table header
fprintf('%-20s | ', 'Parameter');
for c = 1:n_scenarios
    if rules_valid(c)
        fprintf('%-12s | ', scenario_names{c});
    end
end
fprintf('\n%s\n', repmat('-', 1, 85));

elasticities = zeros(n_params, n_scenarios);

for p = 1:n_params
    fprintf('%-20s | ', analysis_params{p, 2});
    
    for c = 1:n_scenarios
        if ~rules_valid(c)
            continue;
        end
        
        % Elasticity: (Delta_Y/Y) / (Delta_X/X)
        cost_base = sens_results(p).costs(idx_base, c);
        cost_max = sens_results(p).costs(end, c);
        cost_min = sens_results(p).costs(1, c);
        
        if cost_base > 0
            elast = ((cost_max - cost_min) / cost_base) / 0.4;  % 40% total variation
            elasticities(p, c) = elast;
            fprintf('%+.3f       | ', elast);
        else
            fprintf('N/A         | ');
        end
    end
    fprintf('\n');
end

%% 6. ROBUSTNESS ANALYSIS
fprintf('\n========================================================================\n');
fprintf('ROBUSTNESS ANALYSIS\n');
fprintf('========================================================================\n\n');

% Coefficient of Variation table
fprintf('Coefficient of Variation (CV) of Costs:\n');
fprintf('%-20s | ', 'Parameter');
for c = 1:n_scenarios
    if rules_valid(c)
        fprintf('%-12s | ', scenario_names{c});
    end
end
fprintf('\n%s\n', repmat('-', 1, 85));

cv_matrix = zeros(n_params, n_scenarios);

for p = 1:n_params
    fprintf('%-20s | ', analysis_params{p, 2});
    
    for c = 1:n_scenarios
        if ~rules_valid(c)
            continue;
        end
        
        cv = 100 * std(sens_results(p).costs(:, c)) / ...
            mean(sens_results(p).costs(:, c));
        cv_matrix(p, c) = cv;
        fprintf('%5.1f%%      | ', cv);
    end
    fprintf('\n');
end

% Identify critical parameters
fprintf('\n--- Critical Parameters (CV > 5%%) ---\n');
for p = 1:n_params
    for c = 1:n_scenarios
        if rules_valid(c) && cv_matrix(p, c) > 5
            fprintf('   %s in %s: CV = %.1f%%\n', ...
                analysis_params{p, 2}, scenario_names{c}, cv_matrix(p, c));
        end
    end
end

% Calculate robustness index
robustness = zeros(n_scenarios, 1);
for c = 1:n_scenarios
    if rules_valid(c)
        robustness(c) = 1 / mean(cv_matrix(:, c));
    end
end

%% 7. VISUALIZATIONS
fprintf('\n--- Generating visualizations ---\n');

% FIGURE 1: Sensitivity Curves by Parameter
figure('Position', [50 50 1800 1200], 'Name', 'Sensitivity Curves');

for p = 1:n_params
    subplot(3, 2, p);
    hold on;
    
    legend_entries = {};
    for c = 1:n_scenarios
        if rules_valid(c)
            plot(variations, sens_results(p).costs(:, c), ...
                scenario_colors{c}, 'LineWidth', 2, 'Marker', 'o', 'MarkerSize', 5);
            legend_entries{end+1} = scenario_names{c};
        end
    end
    
    xlabel('Variation (%)', 'FontSize', 10);
    ylabel('Total Cost (R$)', 'FontSize', 10);
    title(sprintf('Sensitivity: %s', analysis_params{p, 2}), ...
        'FontWeight', 'bold', 'FontSize', 11);
    legend(legend_entries, 'Location', 'best', 'FontSize', 9);
    grid on;
    xline(0, 'k--', 'Alpha', 0.5);
end

sgtitle('Sensitivity Analysis - Costs', 'FontSize', 14, 'FontWeight', 'bold');
saveas(gcf, 'sensitivity_curves.png');

% FIGURE 2: Tornado Charts (Impact Analysis)
figure('Position', [100 100 1600 900], 'Name', 'Tornado Charts');

for c = 1:n_scenarios
    if ~rules_valid(c)
        continue;
    end
    
    subplot(2, 2, c);
    
    impacts = zeros(n_params, 2);
    param_names = cell(n_params, 1);
    
    for p = 1:n_params
        cost_base = sens_results(p).costs(idx_base, c);
        cost_min = min(sens_results(p).costs(:, c));
        cost_max = max(sens_results(p).costs(:, c));
        
        impacts(p, 1) = 100 * (cost_min - cost_base) / cost_base;
        impacts(p, 2) = 100 * (cost_max - cost_base) / cost_base;
        param_names{p} = analysis_params{p, 2};
    end
    
    % Sort by impact magnitude
    [~, idx_sort] = sort(abs(impacts(:,2) - impacts(:,1)), 'descend');
    
    % Create tornado chart
    y_pos = 1:n_params;
    barh(y_pos, impacts(idx_sort, 1), 'FaceColor', [0.8 0.3 0.3], 'EdgeColor', 'none');
    hold on;
    barh(y_pos, impacts(idx_sort, 2), 'FaceColor', [0.3 0.5 0.8], 'EdgeColor', 'none');
    
    set(gca, 'YTick', y_pos, 'YTickLabel', param_names(idx_sort));
    xlabel('Cost Impact (%)', 'FontSize', 10);
    title(sprintf('Tornado Chart - %s', scenario_names{c}), 'FontWeight', 'bold');
    legend({'-20%', '+20%'}, 'Location', 'best');
    xline(0, 'k-', 'LineWidth', 1.5);
    grid on;
end

sgtitle('Impact Analysis - Tornado Charts', 'FontSize', 14, 'FontWeight', 'bold');
saveas(gcf, 'sensitivity_tornado.png');

% FIGURE 3: Response Surface 3D (Level vs Flow)
figure('Position', [150 150 1600 900], 'Name', 'Response Surface');

[X, Y] = meshgrid(variations, variations);
Z = zeros(size(X));

for c = 1:n_scenarios
    if ~rules_valid(c)
        continue;
    end
    
    subplot(2, 2, c);
    
    % Simulate combinations of level and flow variations
    for i = 1:length(variations)
        for j = 1:length(variations)
            factor_level = 1 + variations(i)/100;
            factor_flow = 1 + variations(j)/100;
            
            [cost, ~, ~, ~, ~] = simulate_scenario(...
                Q_inflow_base, rules{c}, volume_initial_base, volume_max_total, ...
                efficiency_base, tariff_normal_base, tariff_peak_base, ...
                Area_level1, Area_level2, level_transition, dt_minutes, ...
                A_pipe, coef_hf, gamma, elevation, peak_start, peak_end, ...
                factor_level, factor_flow);
            
            Z(i, j) = cost;
        end
    end
    
    surf(X, Y, Z);
    xlabel('Level Var. (%)', 'FontSize', 10);
    ylabel('Flow Var. (%)', 'FontSize', 10);
    zlabel('Cost (R$)', 'FontSize', 10);
    title(sprintf('Response Surface - %s', scenario_names{c}), 'FontWeight', 'bold');
    colormap(jet);
    colorbar;
    view(45, 30);
end

sgtitle('Response Surface - Level vs Flow', 'FontSize', 14, 'FontWeight', 'bold');
saveas(gcf, 'sensitivity_surface.png');

% FIGURE 4: Comparative Robustness Analysis
figure('Position', [200 200 1400 800], 'Name', 'Robustness Analysis');

% Subplot 1: Box plots of costs under variation
subplot(2, 2, 1);
box_data = [];
box_groups = [];
valid_names = {};
idx_valid = 0;
for c = 1:n_scenarios
    if rules_valid(c)
        idx_valid = idx_valid + 1;
        valid_names{idx_valid} = scenario_names{c};
        costs_all = [];
        for p = 1:n_params
            costs_all = [costs_all; sens_results(p).costs(:, c)];
        end
        box_data = [box_data; costs_all];
        box_groups = [box_groups; idx_valid * ones(size(costs_all))];
    end
end
boxplot(box_data, box_groups, 'Labels', valid_names);
ylabel('Cost (R$)', 'FontSize', 10);
title('Cost Distribution Under Variation', 'FontWeight', 'bold');
grid on;

% Subplot 2: Overflow sensitivity
subplot(2, 2, 2);
hold on;
legend_entries = {};
for p = 1:2  % Only level and flow
    for c = 1:n_scenarios
        if rules_valid(c)
            plot(variations, sens_results(p).overflows(:, c), ...
                [scenario_colors{c}, '-'], 'LineWidth', 1.5);
        end
    end
end
xlabel('Variation (%)', 'FontSize', 10);
ylabel('Overflow (m³)', 'FontSize', 10);
title('Overflow Sensitivity', 'FontWeight', 'bold');
for c = 1:n_scenarios
    if rules_valid(c)
        legend_entries{end+1} = scenario_names{c};
    end
end
legend(legend_entries, 'Location', 'best');
grid on;

% Subplot 3: Robustness Index
subplot(2, 2, 3);
valid_robustness = robustness(rules_valid);
bar(valid_robustness, 'FaceColor', [0.3 0.5 0.8]);
set(gca, 'XTickLabel', scenario_names(rules_valid));
ylabel('Robustness Index', 'FontSize', 10);
title('Comparative Robustness', 'FontWeight', 'bold');
grid on;

% Subplot 4: Summary table
subplot(2, 2, 4);
axis off;
summary_txt = sprintf('SENSITIVITY SUMMARY\n\n');
summary_txt = sprintf('%s%-12s | Elast. | CV(%%) | Robust.\n', summary_txt, 'Scenario');
summary_txt = sprintf('%s%s\n', summary_txt, repmat('-', 1, 45));

for c = 1:n_scenarios
    if rules_valid(c)
        % Mean elasticity
        elast_mean = mean(elasticities(:, c));
        cv_mean = mean(cv_matrix(:, c));
        
        summary_txt = sprintf('%s%-12s | %5.2f  | %5.1f | %5.2f\n', ...
            summary_txt, scenario_names{c}, elast_mean, cv_mean, robustness(c));
    end
end

% Find most critical parameter
max_cv = 0;
critical_param = '';
critical_scenario = '';
for p = 1:n_params
    for c = 1:n_scenarios
        if rules_valid(c) && cv_matrix(p, c) > max_cv
            max_cv = cv_matrix(p, c);
            critical_param = analysis_params{p, 2};
            critical_scenario = scenario_names{c};
        end
    end
end
summary_txt = sprintf('%s\nMost sensitive parameter:\n', summary_txt);
summary_txt = sprintf('%s%s in %s\n(CV=%.1f%%)\n', ...
    summary_txt, critical_param, critical_scenario, max_cv);

% Find most robust scenario
[max_rob, idx_max_rob] = max(robustness(rules_valid));
valid_scenario_names = scenario_names(rules_valid);
summary_txt = sprintf('%s\nMost robust scenario:\n%s (Index=%.2f)\n', ...
    summary_txt, valid_scenario_names{idx_max_rob}, max_rob);

text(0.05, 0.95, summary_txt, 'FontSize', 11, 'FontName', 'FixedWidth', ...
    'VerticalAlignment', 'top', 'FontWeight', 'bold');

sgtitle('Robustness Analysis', 'FontSize', 14, 'FontWeight', 'bold');
saveas(gcf, 'sensitivity_robustness.png');

% FIGURE 5: Elasticity Heatmap
figure('Position', [250 250 1000 600], 'Name', 'Elasticity Heatmap');

elast_valid = elasticities(:, rules_valid);
valid_names = scenario_names(rules_valid);

imagesc(elast_valid);
colorbar;
% Use coolwarm-style colormap (blue-white-red)
n_colors = 64;
half = floor(n_colors/2);
r1 = linspace(0.2, 1, half)'; g1 = linspace(0.2, 1, half)'; b1 = linspace(0.8, 1, half)';
r2 = linspace(1, 0.8, n_colors-half)'; g2 = linspace(1, 0.2, n_colors-half)'; b2 = linspace(1, 0.2, n_colors-half)';
cmap_rb = [r1 g1 b1; r2 g2 b2];
colormap(cmap_rb);
caxis([-max(abs(elast_valid(:))), max(abs(elast_valid(:)))]);

set(gca, 'XTick', 1:sum(rules_valid), 'XTickLabel', valid_names);
set(gca, 'YTick', 1:n_params, 'YTickLabel', analysis_params(:, 2));
xlabel('Scenario', 'FontSize', 11);
ylabel('Parameter', 'FontSize', 11);
title('Elasticity Heatmap', 'FontWeight', 'bold', 'FontSize', 12);

% Add text annotations
for i = 1:n_params
    for j = 1:sum(rules_valid)
        val = elast_valid(i, j);
        if abs(val) > 0.5
            text_color = 'w';
        else
            text_color = 'k';
        end
        text(j, i, sprintf('%.2f', val), 'HorizontalAlignment', 'center', ...
            'FontSize', 9, 'Color', text_color, 'FontWeight', 'bold');
    end
end

saveas(gcf, 'sensitivity_heatmap.png');

%% 8. EXPORT RESULTS
fprintf('\n========================================================================\n');
fprintf('EXPORTING RESULTS\n');
fprintf('========================================================================\n');

% Sensitivity tables by scenario
for c = 1:n_scenarios
    if ~rules_valid(c)
        continue;
    end
    
    T_sens = table();
    T_sens.Variation_Pct = variations';
    
    for p = 1:n_params
        col_name = strrep(analysis_params{p, 1}, '_', '');
        T_sens.(col_name) = sens_results(p).costs(:, c);
    end
    
    filename = sprintf('sensitivity_%s.csv', scenarios{c});
    writetable(T_sens, filename);
    fprintf('   Saved: %s\n', filename);
end

% Elasticity summary table
T_elast = table();
T_elast.Parameter = analysis_params(:, 2);

for c = 1:n_scenarios
    if rules_valid(c)
        T_elast.(scenario_names{c}) = elasticities(:, c);
    end
end
writetable(T_elast, 'elasticities_comparative.csv');
fprintf('   Saved: elasticities_comparative.csv\n');

% CV summary table
T_cv = table();
T_cv.Parameter = analysis_params(:, 2);

for c = 1:n_scenarios
    if rules_valid(c)
        T_cv.(scenario_names{c}) = cv_matrix(:, c);
    end
end
writetable(T_cv, 'cv_comparative.csv');
fprintf('   Saved: cv_comparative.csv\n');

% Robustness summary
T_robust = table();
T_robust.Scenario = scenario_names(rules_valid)';
T_robust.Robustness_Index = robustness(rules_valid);
T_robust.Mean_Elasticity = mean(elasticities(:, rules_valid), 1)';
T_robust.Mean_CV = mean(cv_matrix(:, rules_valid), 1)';
writetable(T_robust, 'robustness_summary.csv');
fprintf('   Saved: robustness_summary.csv\n');

fprintf('\nFigures saved:\n');
fprintf('   - sensitivity_curves.png\n');
fprintf('   - sensitivity_tornado.png\n');
fprintf('   - sensitivity_surface.png\n');
fprintf('   - sensitivity_robustness.png\n');
fprintf('   - sensitivity_heatmap.png\n');

fprintf('\n========================================================================\n');
fprintf('SENSITIVITY ANALYSIS COMPLETED\n');
fprintf('========================================================================\n');

%% ========================================================================
%  LOCAL FUNCTIONS (must be at end of script file)
%  ========================================================================

function [cost, overflow, starts, level_avg, deficit] = simulate_scenario(...
    Q_inflow, rules_scenario, volume_init, volume_max, ...
    efficiency, tariff_normal, tariff_peak, ...
    Area_lv1, Area_lv2, lv_trans, dt_min, ...
    A_pipe, coef_hf, gamma, elevation, peak_start, peak_end, ...
    factor_level, factor_flow)
    
    % Apply variation factors to rules
    T_start = rules_scenario.Inicio_h;
    T_end = rules_scenario.Fim_h;
    Level_ON = rules_scenario.Nivel_ON_m * factor_level;
    Level_OFF = rules_scenario.Nivel_OFF_m * factor_level;
    Flow_opt = (rules_scenario.Vazao_m3h / 3600) * factor_flow;
    
    % Enforce physical limits
    Level_ON = min(max(Level_ON, 0.5), 6.0);
    Level_OFF = min(max(Level_OFF, 0.1), Level_ON - 0.1);
    Flow_opt = min(max(Flow_opt, 0.01), 0.50);  % 36-1800 m3/h
    
    n = length(Q_inflow);
    volume = volume_init;
    cost = 0;
    overflow = 0;
    deficit = 0;
    starts = 0;
    level_sum = 0;
    pump_state = 0;
    pump_previous = 0;
    
    time_hours = (0:n-1) * dt_min / 60;
    
    for k = 1:n
        hour_of_day = mod(time_hours(k), 24);
        
        % Determine time period
        period = height(rules_scenario);
        for pp = 1:height(rules_scenario)
            if hour_of_day >= T_start(pp) && hour_of_day < T_end(pp)
                period = pp;
                break;
            end
        end
        
        % Calculate level from volume
        if volume <= Area_lv1 * lv_trans
            level = volume / Area_lv1;
        else
            level = lv_trans + (volume - Area_lv1 * lv_trans) / Area_lv2;
        end
        level_sum = level_sum + level;
        
        % ON/OFF control
        if level >= Level_ON(period)
            pump_state = 1;
        elseif level <= Level_OFF(period)
            pump_state = 0;
        end
        
        % Count pump starts (VFD consideration)
        if pump_state > pump_previous
            starts = starts + 1;
        end
        pump_previous = pump_state;
        
        pump_flow = pump_state * Flow_opt(period);
        
        % Cost calculation
        if pump_flow > 0.001
            v = pump_flow / A_pipe;
            hf = coef_hf * v^2;
            H_total = max(elevation + hf - level, 0);
            P_m = (pump_flow * gamma * H_total) / (1000 * efficiency);
            energy = (P_m * dt_min) / 60;
            
            if hour_of_day >= peak_start && hour_of_day < peak_end
                tariff = tariff_peak;
            else
                tariff = tariff_normal;
            end
            
            cost = cost + energy * tariff;
        end
        
        % Water balance
        if k < n
            delta_v = (Q_inflow(k) - pump_flow) * dt_min * 60;
            volume_new = volume + delta_v;
            
            if volume_new > volume_max
                overflow = overflow + (volume_new - volume_max);
                volume = volume_max;
            elseif volume_new < 0
                deficit = deficit - volume_new;
                volume = 0;
            else
                volume = volume_new;
            end
        end
    end
    
    level_avg = level_sum / n;
end
