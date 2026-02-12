%% ========================================================================
%  COMPARACAO DE REGRAS OPERACIONAIS DE OTIMIZACAO
%  Geracao de Tabelas e Graficos para Artigo Cientifico
%  ========================================================================
%  Este codigo carrega as regras de otimizacao geradas para diferentes
%  periodos de calibracao e gera saidas formatadas para publicacao.
%  ========================================================================
clear all; close all; clc;

%% 1. CONFIGURACAO
fprintf('========================================\n');
fprintf(' COMPARACAO DE REGRAS OPERACIONAIS\n');
fprintf('========================================\n\n');

% Definir caminhos dos arquivos
path_semanal     = 'otimizacao_4periodos_semanal.csv';
path_diario_max  = 'otimizacao_4periodos_diario_max.csv';
path_diario_med  = 'otimizacao_4periodos_diario_medio.csv';
path_mensal      = 'otimizacao_4periodos_mensal.csv';

% Nomes dos cenarios para exibicao
nomes_cenarios = {'Weekly', 'Daily Peak', 'Daily Average', 'Monthly'};
nomes_cenarios_pt = {'Semanal', 'Diario Maximo', 'Diario Medio', 'Mensal'};

%% 2. CARREGAMENTO DOS DADOS
fprintf('Carregando arquivos de regras...\n');

% Carregar cada arquivo usando readtable
dados_semanal    = readtable(path_semanal);
dados_diario_max = readtable(path_diario_max);
dados_diario_med = readtable(path_diario_med);
dados_mensal     = readtable(path_mensal);

% Renomear colunas para padronizacao
dados_semanal.Properties.VariableNames = {'Periodo', 'Inicio_h', 'Fim_h', 'Nivel_ON_m', 'Nivel_OFF_m', 'Vazao_m3h'};
dados_diario_max.Properties.VariableNames = {'Periodo', 'Inicio_h', 'Fim_h', 'Nivel_ON_m', 'Nivel_OFF_m', 'Vazao_m3h'};
dados_diario_med.Properties.VariableNames = {'Periodo', 'Inicio_h', 'Fim_h', 'Nivel_ON_m', 'Nivel_OFF_m', 'Vazao_m3h'};
dados_mensal.Properties.VariableNames = {'Periodo', 'Inicio_h', 'Fim_h', 'Nivel_ON_m', 'Nivel_OFF_m', 'Vazao_m3h'};

% Armazenar em cell array para processamento
dados_todos = {dados_semanal, dados_diario_max, dados_diario_med, dados_mensal};

fprintf('Arquivos carregados com sucesso.\n\n');

%% 3. PARAMETROS DO SISTEMA (para referencia)
% Estes valores sao usados para contextualizacao
nivel_maximo = 6.0;      % m
nivel_minimo = 0.0;      % m
Q_bomb_min = 500;        % m3/h
Q_bomb_max = 1450;       % m3/h
hora_pico_inicio = 18;   % hora
hora_pico_fim = 22;      % hora

%% 4. GERAR TABELA COMPARATIVA CONSOLIDADA
fprintf('========================================\n');
fprintf(' TABELA COMPARATIVA - REGRAS OPERACIONAIS\n');
fprintf('========================================\n\n');

% Criar tabela para exportacao LaTeX/Word
n_periodos = 4;
n_cenarios = 4;

% Cabecalho da tabela
fprintf('%-12s | %-8s | %-10s | %-10s | %-10s | %-10s |\n', ...
    'Scenario', 'Period', 'Start (h)', 'End (h)', 'ON (m)', 'OFF (m)', 'Flow (m3/h)');
fprintf('%s\n', repmat('-', 1, 80));

for c = 1:n_cenarios
    dados = dados_todos{c};
    for p = 1:n_periodos
        if p == 1
            cenario_str = nomes_cenarios{c};
        else
            cenario_str = '';
        end
        fprintf('%-12s | %-8d | %10.2f | %10.2f | %10.2f | %10.2f | %10.0f |\n', ...
            cenario_str, p, dados.Inicio_h(p), dados.Fim_h(p), ...
            dados.Nivel_ON_m(p), dados.Nivel_OFF_m(p), dados.Vazao_m3h(p));
    end
    fprintf('%s\n', repmat('-', 1, 80));
end

%% 5. CALCULAR ESTATISTICAS COMPARATIVAS
fprintf('\n========================================\n');
fprintf(' ESTATISTICAS RESUMIDAS\n');
fprintf('========================================\n\n');

% Estrutura para armazenar estatisticas
stats = struct();

for c = 1:n_cenarios
    dados = dados_todos{c};
    
    stats(c).nome = nomes_cenarios{c};
    stats(c).nivel_ON_medio = mean(dados.Nivel_ON_m);
    stats(c).nivel_ON_std = std(dados.Nivel_ON_m);
    stats(c).nivel_OFF_medio = mean(dados.Nivel_OFF_m);
    stats(c).nivel_OFF_std = std(dados.Nivel_OFF_m);
    stats(c).vazao_media = mean(dados.Vazao_m3h);
    stats(c).vazao_std = std(dados.Vazao_m3h);
    stats(c).histerese_media = mean(dados.Nivel_ON_m - dados.Nivel_OFF_m);
    
    % Calcular duracao do periodo noturno (antes das 6h)
    stats(c).duracao_noturno = 0;
    for p = 1:n_periodos
        if dados.Inicio_h(p) < 6
            stats(c).duracao_noturno = stats(c).duracao_noturno + ...
                min(dados.Fim_h(p), 6) - dados.Inicio_h(p);
        end
    end
    
    % Identificar periodo de pico (18-22h)
    for p = 1:n_periodos
        if dados.Inicio_h(p) <= hora_pico_inicio && dados.Fim_h(p) > hora_pico_inicio
            stats(c).nivel_ON_pico = dados.Nivel_ON_m(p);
            stats(c).nivel_OFF_pico = dados.Nivel_OFF_m(p);
            stats(c).vazao_pico = dados.Vazao_m3h(p);
            break;
        elseif dados.Inicio_h(p) > hora_pico_inicio && dados.Inicio_h(p) < hora_pico_fim
            stats(c).nivel_ON_pico = dados.Nivel_ON_m(p);
            stats(c).nivel_OFF_pico = dados.Nivel_OFF_m(p);
            stats(c).vazao_pico = dados.Vazao_m3h(p);
            break;
        end
    end
end

% Exibir tabela de estatisticas
fprintf('%-15s | %-12s | %-12s | %-12s | %-12s |\n', ...
    'Metric', 'Weekly', 'Daily Peak', 'Daily Avg', 'Monthly');
fprintf('%s\n', repmat('-', 1, 75));
fprintf('%-15s | %12.2f | %12.2f | %12.2f | %12.2f |\n', ...
    'ON Level (m)', stats.nivel_ON_medio);
fprintf('%-15s | %12.2f | %12.2f | %12.2f | %12.2f |\n', ...
    'OFF Level (m)', stats.nivel_OFF_medio);
fprintf('%-15s | %12.2f | %12.2f | %12.2f | %12.2f |\n', ...
    'Hysteresis (m)', stats.histerese_media);
fprintf('%-15s | %12.0f | %12.0f | %12.0f | %12.0f |\n', ...
    'Flow (m3/h)', stats.vazao_media);
fprintf('%-15s | %12.2f | %12.2f | %12.2f | %12.2f |\n', ...
    'Peak ON (m)', stats.nivel_ON_pico);
fprintf('%-15s | %12.0f | %12.0f | %12.0f | %12.0f |\n', ...
    'Peak Flow', stats.vazao_pico);

%% 6. FIGURA 1 - COMPARACAO TEMPORAL DOS PERIODOS
fprintf('\n\nGerando graficos...\n');

% Configuracao de cores para publicacao (formato compativel)
cores = [0.2 0.4 0.8;    % Azul - Semanal
         0.8 0.2 0.2;    % Vermelho - Diario Max
         0.2 0.7 0.3;    % Verde - Diario Medio
         0.6 0.4 0.8];   % Roxo - Mensal

% Cores em formato string para gnuplot
cores_str = {'b', 'r', 'g', 'm'};  % Cores basicas

% Figura 1: Timeline dos periodos
fig1 = figure('Position', [100 100 900 400], 'Color', 'w');
set(fig1, 'DefaultAxesFontName', 'Times New Roman');
set(fig1, 'DefaultAxesFontSize', 11);

hold on;
y_offset = 0.8;

for c = 1:n_cenarios
    dados = dados_todos{c};
    y_base = (n_cenarios - c + 1) * y_offset;
    
    for p = 1:n_periodos
        x_start = dados.Inicio_h(p);
        x_end = dados.Fim_h(p);
        width = x_end - x_start;
        
        % Retangulo do periodo
        rectangle('Position', [x_start, y_base-0.3, width, 0.6], ...
            'FaceColor', [cores(c,:) 0.7], ...
            'EdgeColor', cores(c,:), ...
            'LineWidth', 1.5);
        
        % Numero do periodo
        text(x_start + width/2, y_base, sprintf('P%d', p), ...
            'HorizontalAlignment', 'center', ...
            'FontSize', 9, 'FontWeight', 'bold', 'Color', 'w');
    end
    
    % Label do cenario
    text(-1.5, y_base, nomes_cenarios{c}, ...
        'HorizontalAlignment', 'right', ...
        'FontSize', 10, 'FontWeight', 'bold');
end

% Destacar horario de pico
fill([hora_pico_inicio hora_pico_fim hora_pico_fim hora_pico_inicio], ...
     [0 0 n_cenarios*y_offset+0.5 n_cenarios*y_offset+0.5], ...
     [1 0.8 0.6], 'FaceAlpha', 0.2, 'EdgeColor', 'none');
text((hora_pico_inicio+hora_pico_fim)/2, n_cenarios*y_offset+0.35, ...
    'Peak Tariff Period', 'HorizontalAlignment', 'center', ...
    'FontSize', 9, 'FontAngle', 'italic');

xlabel('Hour of Day', 'FontSize', 12, 'FontWeight', 'bold');
xlim([0 24]);
ylim([0 n_cenarios*y_offset+0.5]);
xticks(0:2:24);
yticks([]);
grid on;
set(gca, 'GridAlpha', 0.3, 'Layer', 'top');
box on;

title('Comparison of Operational Periods Across Calibration Scenarios', ...
    'FontSize', 12, 'FontWeight', 'bold');

% Salvar figura 1
print(fig1, 'Fig_Periods_Timeline.png', '-dpng', '-r300');
print(fig1, 'Fig_Periods_Timeline.eps', '-depsc');
saveas(fig1, 'Fig_Periods_Timeline.fig');

%% 7. FIGURA 2 - NIVEIS ON/OFF POR PERIODO
fig2 = figure('Position', [100 100 1000 500], 'Color', 'w');
set(fig2, 'DefaultAxesFontName', 'Times New Roman');
set(fig2, 'DefaultAxesFontSize', 11);

% Subplot para ON levels
subplot(1,2,1);
hold on;

bar_width = 0.18;
x_base = 1:n_periodos;

for c = 1:n_cenarios
    dados = dados_todos{c};
    x_pos = x_base + (c - 2.5) * bar_width;
    bar(x_pos, dados.Nivel_ON_m, bar_width, ...
        'FaceColor', cores(c,:), 'EdgeColor', 'k', 'LineWidth', 0.5);
end

yline(nivel_maximo, 'r--', 'LineWidth', 1.5);
text(4.3, nivel_maximo-0.1, 'Max Level', 'FontSize', 9);

xlabel('Period', 'FontSize', 12, 'FontWeight', 'bold');
ylabel('ON Level (m)', 'FontSize', 12, 'FontWeight', 'bold');
title('(a) Pump Activation Levels', 'FontSize', 11, 'FontWeight', 'bold');
legend(nomes_cenarios, 'Location', 'southeast', 'FontSize', 9);
xlim([0.5 4.5]);
ylim([0 nivel_maximo + 0.5]);
xticks(1:4);
grid on;
set(gca, 'GridAlpha', 0.3);
box on;

% Subplot para OFF levels
subplot(1,2,2);
hold on;

for c = 1:n_cenarios
    dados = dados_todos{c};
    x_pos = x_base + (c - 2.5) * bar_width;
    bar(x_pos, dados.Nivel_OFF_m, bar_width, ...
        'FaceColor', cores(c,:), 'EdgeColor', 'k', 'LineWidth', 0.5);
end

xlabel('Period', 'FontSize', 12, 'FontWeight', 'bold');
ylabel('OFF Level (m)', 'FontSize', 12, 'FontWeight', 'bold');
title('(b) Pump Deactivation Levels', 'FontSize', 11, 'FontWeight', 'bold');
legend(nomes_cenarios, 'Location', 'northeast', 'FontSize', 9);
xlim([0.5 4.5]);
ylim([0 nivel_maximo]);
xticks(1:4);
grid on;
set(gca, 'GridAlpha', 0.3);
box on;

% Salvar figura 2
print(fig2, 'Fig_ON_OFF_Levels.png', '-dpng', '-r300');
print(fig2, 'Fig_ON_OFF_Levels.eps', '-depsc');
saveas(fig2, 'Fig_ON_OFF_Levels.fig');

%% 8. FIGURA 3 - ZONA DE OPERACAO (NIVEL vs HORA) COM VAZAO
fig3 = figure('Position', [100 100 1200 750], 'Color', 'w');
set(fig3, 'DefaultAxesFontName', 'Times New Roman');
set(fig3, 'DefaultAxesFontSize', 11);

for c = 1:n_cenarios
    subplot(2,2,c);
    
    dados = dados_todos{c};
    
    % Criar eixo esquerdo (niveis)
    yyaxis left;
    hold on;
    
    % Desenhar zona de operacao para cada periodo
    horas = 0:0.1:24;
    nivel_ON_cont = zeros(size(horas));
    nivel_OFF_cont = zeros(size(horas));
    
    for i = 1:length(horas)
        h = horas(i);
        for p = 1:n_periodos
            if h >= dados.Inicio_h(p) && h < dados.Fim_h(p)
                nivel_ON_cont(i) = dados.Nivel_ON_m(p);
                nivel_OFF_cont(i) = dados.Nivel_OFF_m(p);
                break;
            end
        end
    end
    
    % Area de operacao
    h_fill = fill([horas fliplr(horas)], [nivel_ON_cont fliplr(nivel_OFF_cont)], ...
        cores(c,:), 'FaceAlpha', 0.3, 'EdgeColor', 'none');
    
    % Linhas ON e OFF
    h_on = stairs([dados.Inicio_h; 24], [dados.Nivel_ON_m; dados.Nivel_ON_m(end)], ...
        'Color', cores(c,:), 'LineWidth', 2);
    h_off = stairs([dados.Inicio_h; 24], [dados.Nivel_OFF_m; dados.Nivel_OFF_m(end)], ...
        '--', 'Color', cores(c,:)*0.7, 'LineWidth', 2);
    
    % Limite maximo
    h_max = yline(nivel_maximo, 'r-', 'LineWidth', 1, 'Alpha', 0.7);
    
    % Destacar pico tarifario
    h_pico = fill([hora_pico_inicio hora_pico_fim hora_pico_fim hora_pico_inicio], ...
         [0 0 nivel_maximo nivel_maximo], ...
         [1 0.6 0.4], 'FaceAlpha', 0.15, 'EdgeColor', 'none');
    
    % Linhas verticais dos periodos
    for p = 2:n_periodos
        xline(dados.Inicio_h(p), ':', 'Color', [0.5 0.5 0.5], 'LineWidth', 1);
    end
    
    ylabel('Level (m)', 'FontSize', 11, 'FontWeight', 'bold');
    ylim([0 nivel_maximo + 0.3]);
    set(gca, 'YColor', 'k');  % Cor preta para uniformizar
    
    % Criar eixo direito (vazao)
    yyaxis right;
    
    % Plotar vazao como degraus
    h_vazao = stairs([dados.Inicio_h; 24], [dados.Vazao_m3h; dados.Vazao_m3h(end)], ...
        '-', 'Color', [0.1 0.1 0.1], 'LineWidth', 2.5);
    
    ylabel('Flow rate (m^3/h)', 'FontSize', 11, 'FontWeight', 'bold');
    ylim([0 Q_bomb_max + 200]);
    set(gca, 'YColor', [0.1 0.1 0.1]);
    
    % Configuracoes gerais
    xlabel('Hour', 'FontSize', 11, 'FontWeight', 'bold');
    title(sprintf('(%c) %s', char(96+c), nomes_cenarios{c}), ...
        'FontSize', 11, 'FontWeight', 'bold');
    
    xlim([0 24]);
    xticks(0:4:24);
    grid on;
    set(gca, 'GridAlpha', 0.3);
    box on;
    
    % Legenda apenas no primeiro subplot
    if c == 1
        legend([h_fill, h_on, h_off, h_max, h_pico, h_vazao], ...
            {'Operating Zone', 'ON Level', 'OFF Level', 'Max Level', 'Peak Period', 'Flow rate'}, ...
            'Location', 'southwest', 'FontSize', 7);
    end
end


% Salvar figura 3
print(fig3, 'Fig_Operating_Zones.png', '-dpng', '-r300');
print(fig3, 'Fig_Operating_Zones.eps', '-depsc');
saveas(fig3, 'Fig_Operating_Zones.fig');

%% 9. FIGURA 4 - VAZOES E HISTERESE
fig4 = figure('Position', [100 100 1000 400], 'Color', 'w');
set(fig4, 'DefaultAxesFontName', 'Times New Roman');
set(fig4, 'DefaultAxesFontSize', 11);

% Subplot 1: Vazoes
subplot(1,2,1);
hold on;

for c = 1:n_cenarios
    dados = dados_todos{c};
    x_pos = x_base + (c - 2.5) * bar_width;
    bar(x_pos, dados.Vazao_m3h, bar_width, ...
        'FaceColor', cores(c,:), 'EdgeColor', 'k', 'LineWidth', 0.5);
end

yline(Q_bomb_min, 'k--', 'LineWidth', 1);
yline(Q_bomb_max, 'k--', 'LineWidth', 1);
text(4.3, Q_bomb_min+30, 'Min', 'FontSize', 8);
text(4.3, Q_bomb_max-30, 'Max', 'FontSize', 8);

xlabel('Period', 'FontSize', 12, 'FontWeight', 'bold');
ylabel('Flow Rate (m^3/h)', 'FontSize', 12, 'FontWeight', 'bold');
title('(a) Pump Flow Rate by Period', 'FontSize', 11, 'FontWeight', 'bold');
legend(nomes_cenarios, 'Location', 'southeast', 'FontSize', 9);
xlim([0.5 4.5]);
ylim([0 Q_bomb_max + 100]);
xticks(1:4);
grid on;
set(gca, 'GridAlpha', 0.3);
box on;

% Subplot 2: Histerese
subplot(1,2,2);
hold on;

for c = 1:n_cenarios
    dados = dados_todos{c};
    histerese = dados.Nivel_ON_m - dados.Nivel_OFF_m;
    x_pos = x_base + (c - 2.5) * bar_width;
    bar(x_pos, histerese, bar_width, ...
        'FaceColor', cores(c,:), 'EdgeColor', 'k', 'LineWidth', 0.5);
end

xlabel('Period', 'FontSize', 12, 'FontWeight', 'bold');
ylabel('Hysteresis (m)', 'FontSize', 12, 'FontWeight', 'bold');
title('(b) Control Hysteresis by Period', 'FontSize', 11, 'FontWeight', 'bold');
legend(nomes_cenarios, 'Location', 'northeast', 'FontSize', 9);
xlim([0.5 4.5]);
xticks(1:4);
grid on;
set(gca, 'GridAlpha', 0.3);
box on;

% Salvar figura 4
print(fig4, 'Fig_Flow_Hysteresis.png', '-dpng', '-r300');
print(fig4, 'Fig_Flow_Hysteresis.eps', '-depsc');
saveas(fig4, 'Fig_Flow_Hysteresis.fig');

%% 10. FIGURA 5 - RADAR CHART COMPARATIVO
fig5 = figure('Position', [100 100 600 550], 'Color', 'w');
set(fig5, 'DefaultAxesFontName', 'Times New Roman');
set(fig5, 'DefaultAxesFontSize', 11);

% Dados para radar (normalizados)
metricas = {'Mean ON Level', 'Mean OFF Level', 'Mean Flow', ...
            'Mean Hysteresis', 'Peak ON Level', 'Peak Flow'};
n_metricas = length(metricas);

dados_radar = zeros(n_cenarios, n_metricas);
for c = 1:n_cenarios
    dados_radar(c,1) = stats(c).nivel_ON_medio / nivel_maximo;
    dados_radar(c,2) = stats(c).nivel_OFF_medio / nivel_maximo;
    dados_radar(c,3) = stats(c).vazao_media / Q_bomb_max;
    dados_radar(c,4) = stats(c).histerese_media / 4;  % Max histerese ~4m
    dados_radar(c,5) = stats(c).nivel_ON_pico / nivel_maximo;
    dados_radar(c,6) = stats(c).vazao_pico / Q_bomb_max;
end

% Criar radar plot
angles = linspace(0, 2*pi, n_metricas+1);
angles = angles(1:end-1);

hold on;
for c = 1:n_cenarios
    valores = [dados_radar(c,:) dados_radar(c,1)];
    ang_plot = [angles angles(1)];
    
    % Linha
    plot(valores .* cos(ang_plot), valores .* sin(ang_plot), ...
        '-o', 'Color', cores(c,:), 'LineWidth', 2, ...
        'MarkerFaceColor', cores(c,:), 'MarkerSize', 6);
end

% Circulos de referencia
for r = 0.25:0.25:1
    th = linspace(0, 2*pi, 100);
    plot(r*cos(th), r*sin(th), ':', 'Color', [0.7 0.7 0.7], 'LineWidth', 0.5);
end

% Linhas radiais e labels
for i = 1:n_metricas
    plot([0 1.1*cos(angles(i))], [0 1.1*sin(angles(i))], ...
        '-', 'Color', [0.7 0.7 0.7], 'LineWidth', 0.5);
    
    % Posicao do label
    label_r = 1.25;
    text(label_r*cos(angles(i)), label_r*sin(angles(i)), metricas{i}, ...
        'HorizontalAlignment', 'center', 'FontSize', 9);
end

axis equal;
axis off;
xlim([-1.5 1.5]);
ylim([-1.5 1.5]);

legend(nomes_cenarios, 'Location', 'southoutside', ...
    'Orientation', 'horizontal', 'FontSize', 10);
title('Comparative Metrics (Normalized)', ...
    'FontSize', 12, 'FontWeight', 'bold');

% Salvar figura 5
print(fig5, 'Fig_Radar_Comparison.png', '-dpng', '-r300');
print(fig5, 'Fig_Radar_Comparison.eps', '-depsc');
saveas(fig5, 'Fig_Radar_Comparison.fig');

%% 11. GERAR TABELA LATEX
fprintf('\n========================================\n');
fprintf(' TABELA LATEX PARA ARTIGO\n');
fprintf('========================================\n\n');

fprintf('\\begin{table}[htbp]\n');
fprintf('\\centering\n');
fprintf('\\caption{Operational rules obtained by multi-objective optimization for different calibration periods}\n');
fprintf('\\label{tab:operational_rules}\n');
fprintf('\\begin{tabular}{llccccr}\n');
fprintf('\\toprule\n');
fprintf('Scenario & Period & Start (h) & End (h) & $h_{ON}$ (m) & $h_{OFF}$ (m) & $Q$ (m$^3$/h) \\\\\n');
fprintf('\\midrule\n');

for c = 1:n_cenarios
    dados = dados_todos{c};
    for p = 1:n_periodos
        if p == 1
            fprintf('%s & %d & %.2f & %.2f & %.2f & %.2f & %d \\\\\n', ...
                nomes_cenarios{c}, p, dados.Inicio_h(p), dados.Fim_h(p), ...
                dados.Nivel_ON_m(p), dados.Nivel_OFF_m(p), round(dados.Vazao_m3h(p)));
        else
            fprintf(' & %d & %.2f & %.2f & %.2f & %.2f & %d \\\\\n', ...
                p, dados.Inicio_h(p), dados.Fim_h(p), ...
                dados.Nivel_ON_m(p), dados.Nivel_OFF_m(p), round(dados.Vazao_m3h(p)));
        end
    end
    if c < n_cenarios
        fprintf('\\midrule\n');
    end
end

fprintf('\\bottomrule\n');
fprintf('\\end{tabular}\n');
fprintf('\\end{table}\n\n');

%% 12. GERAR TABELA DE ESTATISTICAS LATEX
fprintf('\\begin{table}[htbp]\n');
fprintf('\\centering\n');
fprintf('\\caption{Summary statistics of optimized operational rules}\n');
fprintf('\\label{tab:summary_stats}\n');
fprintf('\\begin{tabular}{lcccc}\n');
fprintf('\\toprule\n');
fprintf('Metric & Weekly & Daily Peak & Daily Avg & Monthly \\\\\n');
fprintf('\\midrule\n');
fprintf('Mean $h_{ON}$ (m) & %.2f & %.2f & %.2f & %.2f \\\\\n', ...
    stats(1).nivel_ON_medio, stats(2).nivel_ON_medio, ...
    stats(3).nivel_ON_medio, stats(4).nivel_ON_medio);
fprintf('Mean $h_{OFF}$ (m) & %.2f & %.2f & %.2f & %.2f \\\\\n', ...
    stats(1).nivel_OFF_medio, stats(2).nivel_OFF_medio, ...
    stats(3).nivel_OFF_medio, stats(4).nivel_OFF_medio);
fprintf('Mean hysteresis (m) & %.2f & %.2f & %.2f & %.2f \\\\\n', ...
    stats(1).histerese_media, stats(2).histerese_media, ...
    stats(3).histerese_media, stats(4).histerese_media);
fprintf('Mean flow (m$^3$/h) & %d & %d & %d & %d \\\\\n', ...
    round(stats(1).vazao_media), round(stats(2).vazao_media), ...
    round(stats(3).vazao_media), round(stats(4).vazao_media));
fprintf('Peak period $h_{ON}$ (m) & %.2f & %.2f & %.2f & %.2f \\\\\n', ...
    stats(1).nivel_ON_pico, stats(2).nivel_ON_pico, ...
    stats(3).nivel_ON_pico, stats(4).nivel_ON_pico);
fprintf('Peak period flow (m$^3$/h) & %d & %d & %d & %d \\\\\n', ...
    round(stats(1).vazao_pico), round(stats(2).vazao_pico), ...
    round(stats(3).vazao_pico), round(stats(4).vazao_pico));
fprintf('\\bottomrule\n');
fprintf('\\end{tabular}\n');
fprintf('\\end{table}\n\n');

%% 13. EXPORTAR DADOS PARA CSV
fprintf('========================================\n');
fprintf(' EXPORTANDO DADOS CONSOLIDADOS\n');
fprintf('========================================\n\n');

% Tabela consolidada
fid = fopen('Table_Rules_Consolidated.csv', 'w');
fprintf(fid, 'Scenario,Period,Start_h,End_h,Duration_h,Level_ON_m,Level_OFF_m,Hysteresis_m,Flow_m3h\n');
for c = 1:n_cenarios
    dados = dados_todos{c};
    for p = 1:n_periodos
        fprintf(fid, '%s,%d,%.4f,%.4f,%.4f,%.4f,%.4f,%.4f,%.0f\n', ...
            nomes_cenarios{c}, p, dados.Inicio_h(p), dados.Fim_h(p), ...
            dados.Fim_h(p) - dados.Inicio_h(p), ...
            dados.Nivel_ON_m(p), dados.Nivel_OFF_m(p), ...
            dados.Nivel_ON_m(p) - dados.Nivel_OFF_m(p), ...
            dados.Vazao_m3h(p));
    end
end
fclose(fid);
fprintf('Arquivo salvo: Table_Rules_Consolidated.csv\n');

% Tabela de estatisticas
fid = fopen('Table_Statistics_Summary.csv', 'w');
fprintf(fid, 'Scenario,Mean_ON_m,Std_ON_m,Mean_OFF_m,Std_OFF_m,Mean_Hysteresis_m,Mean_Flow_m3h,Std_Flow_m3h,Peak_ON_m,Peak_Flow_m3h\n');
for c = 1:n_cenarios
    fprintf(fid, '%s,%.4f,%.4f,%.4f,%.4f,%.4f,%.2f,%.2f,%.4f,%.0f\n', ...
        nomes_cenarios{c}, stats(c).nivel_ON_medio, stats(c).nivel_ON_std, ...
        stats(c).nivel_OFF_medio, stats(c).nivel_OFF_std, ...
        stats(c).histerese_media, stats(c).vazao_media, stats(c).vazao_std, ...
        stats(c).nivel_ON_pico, stats(c).vazao_pico);
end
fclose(fid);
fprintf('Arquivo salvo: Table_Statistics_Summary.csv\n');

%% 14. RESUMO FINAL
fprintf('\n========================================\n');
fprintf(' ARQUIVOS GERADOS\n');
fprintf('========================================\n\n');

fprintf('FIGURAS:\n');
fprintf('  1. Fig_Periods_Timeline.png/.eps/.fig\n');
fprintf('  2. Fig_ON_OFF_Levels.png/.eps/.fig\n');
fprintf('  3. Fig_Operating_Zones.png/.eps/.fig\n');
fprintf('  4. Fig_Flow_Hysteresis.png/.eps/.fig\n');
fprintf('  5. Fig_Radar_Comparison.png/.eps/.fig\n');
fprintf('\nTABELAS:\n');
fprintf('  1. Table_Rules_Consolidated.csv\n');
fprintf('  2. Table_Statistics_Summary.csv\n');
fprintf('\nCODIGO LATEX:\n');
fprintf('  - Copiar output do console para documento\n');

fprintf('\n========================================\n');
fprintf(' PROCESSAMENTO CONCLUIDO\n');
fprintf('========================================\n');