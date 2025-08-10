0%% ソーラーカー エネルギーマネジメント：①消費電力 vs 速度グラフ生成 + 対話機能（勾配修正版）
% 依存関係: 基本MATLABのみ
% 実行方法: このスクリプトを直接実行
% 入力: 勾配[%]をターミナルから入力

clear; clc; close all;

%% 1. 初期設定とパラメータ入力
fprintf('=== ソーラーカー 消費電力解析システム（勾配修正版）===\n\n');

% 勾配[%]の入力 ★修正：角度→パーセント勾配★
fprintf('📐 走行条件を設定してください\n');
fprintf('💡 道路標識と同じ表現で入力（例：3%上り坂 → 3, 2%下り坂 → -2）\n');
while true
    gradient_percent = input('勾配を入力してください [%] (上り坂: +, 下り坂: -, 平坦: 0): ');
    
    % 入力値の妥当性チェック
    if isnumeric(gradient_percent) && ~isempty(gradient_percent) && gradient_percent >= -20 && gradient_percent <= 20
        break;
    else
        fprintf('⚠️  無効な入力です。-20%%から+20%%の範囲で数値を入力してください。\n');
    end
end

% 小角度近似による角度計算（参考値）
theta_deg = atand(gradient_percent / 100); % 実際の角度[度]
sin_theta_approx = gradient_percent / 100; % 小角度近似値

fprintf('\n設定完了: 勾配 = %.1f%%\n', gradient_percent);
fprintf('参考：実際の角度 = %.2f°, 小角度近似 sin(θ) = %.4f\n', theta_deg, sin_theta_approx);

if gradient_percent > 0
    fprintf('📈 上り勾配での解析を行います\n\n');
elseif gradient_percent < 0
    fprintf('📉 下り勾配での解析を行います\n\n');
else
    fprintf('➡️  平坦路での解析を行います\n\n');
end

%% 2. 車両・環境パラメータ定義
% 車両諸元
Cd = 0.09;              % 空気抵抗係数 [-]
A = 0.8536;             % 前方投影面積 [m²]
m = 210;                % 車体質量 [kg]
rho = 1.11;             % 空気密度 [kg/m³]
C_rr = 0.003;           % 転がり抵抗係数 [-]
g = 9.81;               % 重力加速度 [m/s²]

% 電気系パラメータ
eta_motor = 0.95;       % モーター効率 [-]
P_ctrl = 10;            % 制御系消費 [W]
P_aux = 0;             % 補機消費 [W]

% 環境条件
V_wind = 0;             % 風速 [m/s] (無風状態と仮定)

% 計算用パラメータ
speed_range = 10:5:120; % 速度範囲 [km/h]
V_ms = speed_range / 3.6; % 速度を m/s に変換

%% 3. 消費電力計算関数の定義（★修正版★）
function [P_total, P_motor, P_air, P_roll, P_slope] = calculatePowerConsumption(speed_kmh, params)
    % 速度を m/s に変換
    V = speed_kmh / 3.6;
    
    % 空気抵抗電力
    P_air = 0.5 * params.rho * params.Cd * params.A * (V + params.V_wind)^2 * V;
    
    % 転がり抵抗電力（勾配による法線力変化を考慮）
    cos_theta_approx = sqrt(1 - (params.gradient_percent/100)^2); % cos(θ) ≈ √(1-sin²(θ))
    P_roll = params.C_rr * params.m * params.g * cos_theta_approx * V;
    
    % ★修正：勾配抵抗電力（小角度近似使用）★
    % P_slope = m × g × sin(θ) × V
    % 小角度近似: sin(θ) ≈ 勾配[%] / 100
    P_slope = params.m * params.g * (params.gradient_percent / 100) * V;
    
    % 加速抵抗電力（定速なので0）
    P_accel = 0;
    
    % 機械出力
    P_mech = P_air + P_roll + P_slope + P_accel;
    
    % モーター電気出力
    P_motor = P_mech / params.eta_motor;
    
    % 総消費電力
    P_total = P_motor + params.P_ctrl + params.P_aux;
end

%% 4. パラメータ構造体の作成
params = struct('Cd', Cd, 'A', A, 'm', m, 'rho', rho, 'C_rr', C_rr, 'g', g, ...
                'eta_motor', eta_motor, 'P_ctrl', P_ctrl, 'P_aux', P_aux, ...
                'V_wind', V_wind, 'gradient_percent', gradient_percent);

%% 5. 消費電力[W] vs 速度[km/h]の計算（グラフ用）
fprintf('=== 消費電力計算中（勾配 %.1f%%）===\n', gradient_percent);

% 各速度での消費電力計算
P_total = zeros(size(V_ms));
P_air_array = zeros(size(V_ms));     % 空気抵抗電力保存用
P_roll_array = zeros(size(V_ms));    % 転がり抵抗電力保存用
P_slope_array = zeros(size(V_ms));   % 勾配抵抗電力保存用
P_mech_array = zeros(size(V_ms));    % 機械出力保存用
P_motor_array = zeros(size(V_ms));   % モーター電気出力保存用

for i = 1:length(V_ms)
    [P_total(i), P_motor_array(i), P_air_array(i), P_roll_array(i), P_slope_array(i)] = ...
        calculatePowerConsumption(speed_range(i), params);
    P_mech_array(i) = P_motor_array(i) * eta_motor; % 機械出力を逆算
end

%% 6. グラフ生成
figure('Position', [100, 100, 1000, 600]);

% メイングラフ：総消費電力 vs 速度
plot(speed_range, P_total, 'b-', 'LineWidth', 3);
hold on;

% 内訳表示
plot(speed_range, P_motor_array, 'r--', 'LineWidth', 2);
plot(speed_range, P_air_array, 'g:', 'LineWidth', 2);
plot(speed_range, P_roll_array, 'm-.', 'LineWidth', 2);

% 勾配抵抗を表示（0でない場合のみ）
if gradient_percent ~= 0
    plot(speed_range, P_slope_array, 'c--', 'LineWidth', 2);
    legend_labels = {'総消費電力', 'モーター電力', '空気抵抗電力', '転がり抵抗電力', '勾配抵抗電力'};
else
    legend_labels = {'総消費電力', 'モーター電力', '空気抵抗電力', '転がり抵抗電力'};
end

grid on;
xlabel('速度 [km/h]', 'FontSize', 12);
ylabel('消費電力 [W]', 'FontSize', 12);

% タイトルに勾配情報を追加
if gradient_percent > 0
    title_str = sprintf('①消費電力 vs 速度特性（上り勾配 %.1f%%）', gradient_percent);
elseif gradient_percent < 0
    title_str = sprintf('①消費電力 vs 速度特性（下り勾配 %.1f%%）', abs(gradient_percent));
else
    title_str = '①消費電力 vs 速度特性（平坦路）';
end
title(title_str, 'FontSize', 14);

legend(legend_labels, 'Location', 'northwest');
xlim([min(speed_range), max(speed_range)]);
ylim([min(0, min(P_total)*1.1), max(P_total)*1.1]); % 負の値も考慮

% グラフの見た目を改善
set(gca, 'FontSize', 11);
box on;

%% 7. 勾配抵抗の理論値確認表示
fprintf('\n=== 勾配抵抗の計算確認 ===\n');
fprintf('車両質量: %.0f kg\n', m);
fprintf('勾配: %.1f%% (小角度近似 sin(θ) = %.4f)\n', gradient_percent, sin_theta_approx);
fprintf('60km/h時の勾配抵抗力: %.1f N\n', m * g * sin_theta_approx);
fprintf('60km/h時の勾配抵抗電力: %.1f W\n', m * g * sin_theta_approx * (60/3.6));

%% 8. 結果出力とデータ保存
fprintf('\n=== 計算結果サマリー（勾配 %.1f%%）===\n', gradient_percent);
fprintf('速度範囲: %.1f - %.1f km/h\n', min(speed_range), max(speed_range));
fprintf('最大消費電力: %.1f W (%.1f km/h時)\n', max(P_total), speed_range(P_total==max(P_total)));
fprintf('最小消費電力: %.1f W (%.1f km/h時)\n', min(P_total), speed_range(P_total==min(P_total)));

% 特定速度での内訳表示
target_speeds = [40, 60, 80, 100]; % 代表速度 [km/h]
fprintf('\n=== 代表速度での消費内訳 ===\n');
for target_speed = target_speeds
    [~, idx] = min(abs(speed_range - target_speed));
    actual_speed = speed_range(idx);
    fprintf('%.0f km/h時: 総計%.0fW (モーター%.0fW + 制御%.0fW + 補機%.0fW)\n', ...
        actual_speed, P_total(idx), P_motor_array(idx), P_ctrl, P_aux);
    if gradient_percent ~= 0
        fprintf('  内訳: 空気抵抗%.0fW + 転がり抵抗%.0fW + 勾配抵抗%.0fW\n', ...
            P_air_array(idx), P_roll_array(idx), P_slope_array(idx));
    else
        fprintf('  内訳: 空気抵抗%.0fW + 転がり抵抗%.0fW\n', ...
            P_air_array(idx), P_roll_array(idx));
    end
end

% データをテーブル形式で保存
result_table = table(speed_range', P_total', P_motor_array', P_air_array', P_roll_array', P_slope_array', ...
    'VariableNames', {'Speed_kmh', 'Total_Power_W', 'Motor_Power_W', 'Air_Resistance_W', 'Rolling_Resistance_W', 'Slope_Resistance_W'});

save('power_consumption_results.mat', 'result_table');
fprintf('\n結果データを "power_consumption_results.mat" に保存しました\n');

%% 9. ★対話型速度入力・消費電力出力機能★
fprintf('\n' + string(repmat('=', 1, 50)) + '\n');
fprintf('=== 対話型消費電力計算機能（勾配 %.1f%%）===\n', gradient_percent);
fprintf('任意の速度を入力すると、その時の消費電力を計算します\n');
fprintf('終了するには 0 を入力してください\n');
fprintf(string(repmat('=', 1, 50)) + '\n\n');

while true
    % 速度入力の受け取り
    user_speed = input('速度を入力してください [km/h]: ');
    
    % 終了条件をチェック
    if isempty(user_speed) || user_speed <= 0
        fprintf('プログラムを終了します。\n');
        break;
    end
    
    % 入力値の妥当性チェック
    if ~isnumeric(user_speed) || user_speed > 200
        fprintf('⚠️  無効な入力です。0-200 km/h の範囲で数値を入力してください。\n\n');
        continue;
    end
    
    % 消費電力計算
    [P_total_calc, P_motor_calc, P_air_calc, P_roll_calc, P_slope_calc] = ...
        calculatePowerConsumption(user_speed, params);
    
    % 結果表示
    fprintf('\n--- %.1f km/h での消費電力計算結果（勾配 %.1f%%）---\n', user_speed, gradient_percent);
    fprintf('🔋 総消費電力:   %.1f W\n', P_total_calc);
    fprintf('⚙️  モーター電力: %.1f W\n', P_motor_calc);
    fprintf('💨 空気抵抗:     %.1f W\n', P_air_calc);
    fprintf('🛞 転がり抵抗:   %.1f W\n', P_roll_calc);
    
    % 勾配抵抗を表示（0でない場合のみ）
    if gradient_percent ~= 0
        if gradient_percent > 0
            fprintf('⛰️  上り勾配抵抗: %.1f W\n', P_slope_calc);
        else
            fprintf('⛷️  下り勾配回生: %.1f W\n', P_slope_calc);
        end
    end
    
    fprintf('🖥️  制御系:       %.1f W\n', P_ctrl);
    fprintf('🔧 補機:         %.1f W\n', P_aux);
    
    % 理論値との比較表示
    slope_force_theoretical = m * g * (gradient_percent / 100);
    slope_power_theoretical = slope_force_theoretical * (user_speed / 3.6);
    fprintf('\n📊 勾配抵抗の理論値確認:\n');
    fprintf('   勾配抵抗力: %.1f N\n', slope_force_theoretical);
    fprintf('   勾配抵抗電力: %.1f W (理論値)\n', slope_power_theoretical);
    
    fprintf('\n' + string(repmat('-', 1, 40)) + '\n\n');
end

%% 10. 使用パラメータと計算式の表示
fprintf('\n=== 使用パラメータと計算式 ===\n');
fprintf('勾配: %.1f%% (入力値)\n', gradient_percent);
fprintf('小角度近似: sin(θ) ≈ %.4f\n', sin_theta_approx);
fprintf('実際の角度: θ = %.2f°\n', theta_deg);
fprintf('\n★修正された勾配抵抗式★\n');
fprintf('P_slope = m × g × sin(θ) × V\n');
fprintf('       ≈ m × g × (勾配%% / 100) × V\n');
fprintf('       = %.0f × %.2f × (%.1f / 100) × V\n', m, g, gradient_percent);
fprintf('       = %.3f × V [W] (V in m/s)\n', m * g * (gradient_percent / 100));
