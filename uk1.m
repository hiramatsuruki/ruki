%% ソーラーカー動的エネマネシステム（v20.0: 消費ゼロ充電・高度なバッテリー運用モデル）
%
% 概要: ユーザーの要望に基づき、朝夕の充電時間中の消費電力を厳密にゼロに修正。
%       補機電力の消費を「レース時間中のみ」に限定し、充電時間中は純粋な充電のみを行う。
%       これにより、バッテリー運用戦略の現実性と正確性をさらに向上させた。

%% 0. 環境初期化
clear; clc; close all;
fprintf('=== ソーラーカー動的エネマネシステム（v20.0: 消費ゼロ充電・高度なバッテリー運用モデル） ===\n');

%% 1. 基本パラメータ設定
GOAL_DISTANCE_KM = 3022;
RACE_DATETIME_START = datetime(2025,8,24,8,0,0);
SIM_STEP_HOURS = 1; % シミュレーションの時間ステップを1時間に設定

fprintf('\n=== レース計画設定 ===\n');
fprintf('戦略: 最適合計レース時間(X)の探索 & ゴール時バッテリーゼロ目標 (高度なバッテリー運用)\n');
fprintf('目標: %.0fkm完走\n', GOAL_DISTANCE_KM);

BATTERY_CAPACITY_WH = 3500.0;
BATTERY_CHARGE_LIMIT_PERCENT = 0.95; % レース時間中のバッテリー充電上限 (95%)
SPEED_LIMIT_FOR_SPILL_PREVENTION = 100; % 充電ロス防止のための加速上限 (km/h)
INITIAL_FIXED_SPEED_KMH = 80; % 最初のCPまでの固定速度

vehicle = struct();
vehicle.A = 0.8536; vehicle.Cd = 0.09; vehicle.mass = 210; vehicle.Crr = 0.003;
vehicle.rho = 1.1075; vehicle.eta_inverter = 0.98; 
vehicle.P_aux_w = 10; % 補機電力の定義は残すが、適用はロジックで制御
vehicle.R_coil = 0.13; vehicle.K_t = 0.15; vehicle.K_iron = 0.0001;
vehicle.P_mech_loss = 5; vehicle.wheel_radius = 0.25;
g = 9.81;

%% 2. ルートと発電データの読み込み
fprintf('Step 1 & 2: パラメータとデータ読み込み中...\n');
route_table = readtable('route_km.csv');
route_table.Properties.VariableNames = {'distance_km', 'latitude', 'longitude', 'elevation_m'};
cp_distances = [0, 315, 583, 987, 1193, 1495, 1771, 2184, 2439, 2726, 3022];
cp_suffixes = {'st', 'cp1', 'cp2', 'cp3', 'cp4', 'cp5', 'cp6', 'cp7', 'cp8', 'cp9', 'go'};
cp_solar_data = cell(length(cp_suffixes), 1);
for i = 1:length(cp_suffixes)
    filename = sprintf('solar_power_data_20250824_0829_sample_%s.csv', cp_suffixes{i});
    try
        solar_table = readtable(filename);
        if ismember('PowerOutput_W', solar_table.Properties.VariableNames)
            solar_table.Properties.VariableNames{'PowerOutput_W'} = 'Power_W';
        end
        if iscell(solar_table.DateTime), solar_table.DateTime = datetime(solar_table.DateTime, 'InputFormat', 'yyyy/MM/dd HH:mm'); end
        solar_table.Power_Wh_per_hour = solar_table.Power_W * (60/60);
        cp_solar_data{i} = solar_table;
    catch ME
        fprintf('エラー: ファイル "%s" が見つからないか、形式が正しくありません。\n', filename);
        fprintf('エラーメッセージ: %s\n', ME.message);
        return;
    end
end
fprintf('データ読み込み完了\n');

%% 3. 【ステップ1】 最適合計レース時間 X の探索
fprintf('\nStep 3: 最適な合計レース時間を探索中 (0 < X <= 54)...\n');
best_X_hours = -1;
min_final_battery_positive = inf; 

search_range_hours = 30:1:54; 

for X_hours = search_range_hours
    [final_dist, final_batt, ~, total_charge_loss] = run_simulation_for_X_hours(X_hours, BATTERY_CAPACITY_WH, vehicle, g, route_table, cp_solar_data, cp_distances, GOAL_DISTANCE_KM, RACE_DATETIME_START, SIM_STEP_HOURS, BATTERY_CHARGE_LIMIT_PERCENT, SPEED_LIMIT_FOR_SPILL_PREVENTION, INITIAL_FIXED_SPEED_KMH, false);
    
    fprintf('仮説 %d時間プラン: 到達距離 %.1f km, 最終残量 %.1f Wh, 総充電ロス %.1f Wh\n', X_hours, final_dist, final_batt, total_charge_loss);
    
    if final_dist >= GOAL_DISTANCE_KM && final_batt >= 0
        if final_batt < min_final_battery_positive
            min_final_battery_positive = final_batt;
            best_X_hours = X_hours;
        end
    end
end

if best_X_hours == -1
    fprintf('探索範囲内でゴール可能な計画が見つかりませんでした。車両性能やレース時間を再検討してください。\n');
    return;
end

fprintf('\n★★ 最適な合計レース時間は %d 時間と判断されました ★★\n', best_X_hours);

%% 4. 【ステップ2】 最適計画での本番シミュレーション実行
fprintf('\nStep 4: %d時間計画での本番シミュレーションを実行します...\n\n', best_X_hours);
[~, ~, sim_results, total_charge_loss_final] = run_simulation_for_X_hours(best_X_hours, BATTERY_CAPACITY_WH, vehicle, g, route_table, cp_solar_data, cp_distances, GOAL_DISTANCE_KM, RACE_DATETIME_START, SIM_STEP_HOURS, BATTERY_CHARGE_LIMIT_PERCENT, SPEED_LIMIT_FOR_SPILL_PREVENTION, INITIAL_FIXED_SPEED_KMH, true);

final_row = sim_results(end,:);
goal_reached = final_row.Distance_km >= GOAL_DISTANCE_KM;

fprintf('\n=== シミュレーション完了 ===\n');
if goal_reached
    fprintf('★★★★★★★★★★★★★★★★★★★★★★★★★★★★★★\n');
    fprintf('        祝！ %.0f km ゴールしました！\n', GOAL_DISTANCE_KM);
    fprintf('★★★★★★★★★★★★★★★★★★★★★★★★★★★★★★\n');
    fprintf('ゴール時刻: %s\n', datestr(final_row.Time, 'yyyy/mm/dd HH:MM:SS'));
    fprintf('ゴール時バッテリー残量: %.1f Wh\n', final_row.Battery_Wh);
else
    fprintf('シミュレーション期間内にゴールできませんでした。\n');
    fprintf('最終到達距離: %.1f km\n', final_row.Distance_km);
    fprintf('最終バッテリー残量: %.1f Wh\n', final_row.Battery_Wh);
end
fprintf('総充電ロス（取りこぼし）: %.1f Wh\n', total_charge_loss_final);

%% 5. 結果可視化
fprintf('\nStep 5: 結果グラフを作成中...\n');
figure('Name', 'ソーラーカーレース シミュレーション結果 (v20.0)', 'Position', [100, 100, 1600, 700]);
hold on; grid on;
RACE_DURATION_DAYS = ceil(best_X_hours / 9);
for day = 0:RACE_DURATION_DAYS-1
    day_start = datetime(2025,8,24,0,0,0) + days(day);
    patch([day_start+hours(6)+minutes(20), day_start+hours(8), day_start+hours(8), day_start+hours(6)+minutes(20)], [0, 0, BATTERY_CAPACITY_WH*1.1, BATTERY_CAPACITY_WH*1.1], [0.8 0.95 1], 'EdgeColor', 'none', 'FaceAlpha', 0.7, 'DisplayName', '朝/夕充電');
    patch([day_start+hours(8), day_start+hours(17), day_start+hours(17), day_start+hours(8)], [0, 0, BATTERY_CAPACITY_WH*1.1, BATTERY_CAPACITY_WH*1.1], [1 1 0.8], 'EdgeColor', 'none', 'FaceAlpha', 0.7, 'DisplayName', 'レース時間');
    patch([day_start+hours(17), day_start+hours(19)+minutes(10), day_start+hours(19)+minutes(10), day_start+hours(17)], [0, 0, BATTERY_CAPACITY_WH*1.1, BATTERY_CAPACITY_WH*1.1], [0.8 0.95 1], 'EdgeColor', 'none', 'FaceAlpha', 0.7, 'HandleVisibility', 'off');
end
plot(sim_results.Time, sim_results.Battery_Wh, 'b-', 'LineWidth', 2.5, 'DisplayName', 'バッテリー残量');
for day = 0:RACE_DURATION_DAYS
     day_start = datetime(2025,8,24,0,0,0) + days(day);
     if day < RACE_DURATION_DAYS
         xline(day_start + hours(8), 'k--', 'HandleVisibility','off');
         xline(day_start + hours(17), 'k--', 'HandleVisibility','off');
     end
end
if goal_reached
    xline(final_row.Time, 'r-', 'LineWidth', 2.5, 'DisplayName', sprintf('Goal: %s', datestr(final_row.Time, 'HH:MM')));
end
title(sprintf('バッテリー残量推移（最適 %d 時間プラン・高度なバッテリー運用）', best_X_hours), 'FontSize', 16);
xlabel('日時', 'FontSize', 12);
ylabel('バッテリー残量 [Wh]', 'FontSize', 12);
ylim([min(0, min(sim_results.Battery_Wh)) * 1.1, BATTERY_CAPACITY_WH * 1.05]);
RACE_DATETIME_END = dateshift(RACE_DATETIME_START, 'start', 'day') + days(RACE_DURATION_DAYS-1) + hours(17);
xlim_end = RACE_DATETIME_END + hours(3);
if goal_reached, xlim_end = final_row.Time + hours(2); end
xlim([RACE_DATETIME_START - hours(2), xlim_end]);
legend('Location', 'southwest', 'FontSize', 10);
datetick('x', 'mm/dd HH:MM', 'keeplimits', 'keepticks');
xtickangle(30);
hold off;
fprintf('グラフ作成完了。\n');

%% 6. ローカル関数群
% --- ★★★ v20.0 メインシミュレーション関数（消費ゼロ充電） ★★★ ---
function [final_dist, final_batt, sim_results, total_charge_loss] = run_simulation_for_X_hours(X_hours, battery_cap, vehicle, g, route_table, solar_data, cp_dist, goal_dist, start_date, step_h, race_charge_limit_percent, speed_limit_for_spill, initial_fixed_speed_kmh, verbose)
    
    total_gen_prediction = predict_total_generation(X_hours, start_date, solar_data, cp_dist);
    total_energy_budget = battery_cap + total_gen_prediction;
    hourly_consumption_target = total_energy_budget / X_hours;

    sim_results = table();
    current_batt = battery_cap;
    current_dist = 0;
    
    RACE_DURATION_DAYS = ceil(X_hours / 9);
    total_charge_loss = 0; 
    
    if verbose
        fprintf('目標消費/時: %.1f Wh | 総エネルギー予算: %.1f Wh\n', hourly_consumption_target, total_energy_budget);
    end
    
    % --- 最初のデータポイントを記録 (Day 1, 8:00 AM) ---
    % 初日の朝充電を適用 (消費ゼロ)
    day1_morning_gen = get_charge_generation(start_date - hours(1) - minutes(40), start_date, current_dist, solar_data, cp_dist);
    [current_batt_after_morning_charge, charge_loss_morning] = apply_charge_limit(current_batt, day1_morning_gen, battery_cap, 1.0); % 100%制限
    total_charge_loss = total_charge_loss + charge_loss_morning;

    % 8:00 AM の状態を記録 (消費ゼロ)
    initial_row = {start_date, current_batt_after_morning_charge, current_dist, 0, day1_morning_gen, 0, charge_loss_morning, 'Race Start'};
    sim_results = [sim_results; initial_row];
    current_batt = current_batt_after_morning_charge; % 以降の計算のために更新
    
    total_hours_raced = 0;
    for day = 1:RACE_DURATION_DAYS
        day_start_time = dateshift(start_date, 'start', 'day') + days(day-1);
        
        % 2日目以降の朝充電 (6:20 - 8:00)
        if day > 1
            morning_gen = get_charge_generation(day_start_time + hours(6) + minutes(20), day_start_time + hours(8), current_dist, solar_data, cp_dist);
            [current_batt, charge_loss_step] = apply_charge_limit(current_batt, morning_gen, battery_cap, 1.0); % 100%制限
            total_charge_loss = total_charge_loss + charge_loss_step;
            % グラフに朝充電後の点を追加 (消費ゼロ)
            sim_results = [sim_results; {day_start_time + hours(8), current_batt, current_dist, 0, morning_gen, 0, charge_loss_step, '朝充電完了'}];
        end

        if verbose && day > 1, fprintf('--- Day %d ---\n', day); end
        if verbose
            fprintf('時刻 | 消費(Wh) | 発電(Wh) | 速度(km/h) | 距離(km) | 残量(Wh) | ロス(Wh) | 状態\n');
            fprintf('-----------------------------------------------------------------------------------------\n');
        end
        
        for h = 8:16 % レース時間 (8:00 - 17:00)
            if total_hours_raced >= X_hours, break; end
            
            current_time = day_start_time + hours(h);
            
            actual_generation = get_hourly_generation(current_time, current_dist, solar_data, cp_dist);
            
            % --- 1. この時間で消費すべき目標エネルギーを決定 ---
            target_speed_kmh_for_calc = 0;
            target_energy_for_speed_wh = 0;
            strategy = "";
            
            if current_dist < cp_dist(2) % ★★★ 最初のCP (キャサリン) まで ★★★
                target_speed_kmh_for_calc = initial_fixed_speed_kmh; % 80km/hに固定
                % calculateConsumptionAtSpeed_PropulsionOnly は補機電力を含まない
                target_energy_for_speed_wh = calculateConsumptionAtSpeed_PropulsionOnly(target_speed_kmh_for_calc, current_dist, route_table, vehicle, g, step_h*60) + vehicle.P_aux_w * step_h; % 補機電力を加算
                strategy = "序盤固定80km/h";
            else % CP1以降は通常の予算厳守走行 + ロス防止加速
                target_speed_kmh_for_calc = 0; 
                target_energy_for_speed_wh = hourly_consumption_target; % 基本は予算厳守
                strategy = "予算厳守走行";
                
                if (current_batt + actual_generation) > (battery_cap * race_charge_limit_percent)
                    strategy = "ロス防止走行";
                    % calculateConsumptionAtSpeed_PropulsionOnly は補機電力を含まない
                    consumption_at_100kmh = calculateConsumptionAtSpeed_PropulsionOnly(speed_limit_for_spill, current_dist, route_table, vehicle, g, step_h*60) + vehicle.P_aux_w * step_h; % 補機電力を加算
                    target_energy_for_speed_wh = max(hourly_consumption_target, consumption_at_100kmh);
                end
            end
            
            % --- 2. 目標エネルギーで走った場合の速度と消費量（補機電力含む）を計算 ---
            [speed_kmh_calculated, consumption_wh_calculated_total] = calculateOptimalSpeed(target_energy_for_speed_wh, current_dist, route_table, vehicle, g, step_h);
            
            % --- 3. バッテリー枯渇防止チェック (最優先) ---
            % この速度で走るためにバッテリーから持ち出す必要がある量
            battery_draw_needed = consumption_wh_calculated_total - actual_generation;
            
            if current_batt < battery_draw_needed % バッテリーが足りない場合
                actual_speed_kmh = 0; % 走行停止
                step_consumption_wh = vehicle.P_aux_w * (step_h * 60 / 60); % 補機電力のみ消費
                strategy = "バッテリー枯渇";
            else % バッテリーが足りる場合
                actual_speed_kmh = speed_kmh_calculated;
                step_consumption_wh = consumption_wh_calculated_total;
                
                % ロス防止走行の場合、速度を100km/hに制限 (calculateOptimalSpeedが100km/h超を出す可能性もあるため)
                if strcmp(strategy, "ロス防止走行") && actual_speed_kmh > speed_limit_for_spill
                    actual_speed_kmh = speed_limit_for_spill;
                    % 速度を制限した場合、実際の消費量も再計算 (補機電力含む)
                    step_consumption_wh = calculateConsumptionAtSpeed_PropulsionOnly(actual_speed_kmh, current_dist, route_table, vehicle, g, step_h*60) + vehicle.P_aux_w * step_h;
                end
            end
            
            % --- 4. バッテリー更新 ---
            current_batt = current_batt - step_consumption_wh;
            
            % 5. 発電分を加算 (レース中は95%制限適用)
            [current_batt, charge_loss_step] = apply_charge_limit(current_batt, actual_generation, battery_cap, race_charge_limit_percent);
            total_charge_loss = total_charge_loss + charge_loss_step;
            
            % 6. 距離更新
            current_dist = current_dist + actual_speed_kmh * step_h;
            
            new_row = {current_time, current_batt, current_dist, actual_speed_kmh, actual_generation, step_consumption_wh, charge_loss_step, strategy};
            sim_results = [sim_results; new_row];
            
            if verbose
                fprintf('%s | %8.1f | %8.1f | %10.1f | %8.1f | %.1f | %.1f | %s\n', ...
                    datestr(current_time, 'HH:MM'), step_consumption_wh, actual_generation, actual_speed_kmh, current_dist, current_batt, charge_loss_step, strategy);
            end
            
            total_hours_raced = total_hours_raced + 1;
            if current_dist >= goal_dist, break; end
        end
        
        % 夕方充電 (17:00 - 19:10)
        evening_gen = get_charge_generation(day_start_time + hours(17) + minutes(10), day_start_time + hours(19) + minutes(10), current_dist, solar_data, cp_dist);
        [current_batt, charge_loss_step] = apply_charge_limit(current_batt, evening_gen, battery_cap, 1.0); % 100%制限
        total_charge_loss = total_charge_loss + charge_loss_step;
        
        % グラフに夕方充電後の点を追加 (消費ゼロ)
        sim_results = [sim_results; {day_start_time + hours(19) + minutes(10), current_batt, current_dist, 0, evening_gen, 0, charge_loss_step, '夕方充電完了'}];

        if current_dist >= goal_dist, break; end
    end
    
    sim_results.Properties.VariableNames = {'Time', 'Battery_Wh', 'Distance_km', 'Speed_kmh', 'Generation_Wh', 'Consumption_Wh', 'ChargeLoss_Wh', 'Event'};
    final_dist = current_dist;
    final_batt = current_batt;
end

% --- ★★★ v20.0 変更点: calculateOptimalSpeed の引数と内部ロジックを修正 ★★★
function [speed_kmh, total_consumption_wh] = calculateOptimalSpeed(target_total_energy_wh, current_distance_km, route_table, vehicle, g, step_minutes)
    % target_total_energy_wh: このステップで消費したい「総エネルギー」（走行＋補機）
    
    % 補機電力のみの消費
    aux_only_consumption_wh = vehicle.P_aux_w * (step_minutes / 60);

    % もし目標総エネルギーが補機電力以下なら、走行はゼロ
    if target_total_energy_wh <= aux_only_consumption_wh
        speed_kmh = 0; 
        total_consumption_wh = aux_only_consumption_wh; % 補機電力は消費される
        return;
    end
    
    % 走行に必要なエネルギー (目標総エネルギー - 補機電力)
    energy_for_propulsion_wh = target_total_energy_wh - aux_only_consumption_wh;

    % 走行に必要なエネルギーを達成する速度を探索する関数
    propulsion_consumption_func = @(v_ms) calculateConsumptionAtSpeed_PropulsionOnly(v_ms * 3.6, current_distance_km, route_table, vehicle, g, step_minutes);
    
    % 目標関数: 走行に必要なエネルギー - 走行消費 = 0
    target_func = @(v_ms) propulsion_consumption_func(v_ms) - energy_for_propulsion_wh;
    
    try
        v_ms_optimal = fzero(target_func, [0, 50], optimset('Display', 'off'));
    catch
        % fzeroが解を見つけられない場合、範囲の端を試す
        if target_func(50) < 0 % 50m/sでもエネルギーが余るなら、50m/sが最適
            v_ms_optimal = 50; 
        else % 50m/sでもエネルギーが足りないなら、走行はゼロ
            v_ms_optimal = 0; 
        end
    end

    if ~isreal(v_ms_optimal) || v_ms_optimal < 0, v_ms_optimal = 0; end
    
    speed_kmh = v_ms_optimal * 3.6;
    
    % 最終的な総消費量 (走行 + 補機)
    total_consumption_wh = calculateConsumptionAtSpeed_PropulsionOnly(speed_kmh, current_distance_km, route_table, vehicle, g, step_minutes) + aux_only_consumption_wh;
end

% --- ★★★ v20.0 変更点: calculateConsumptionAtSpeed_PropulsionOnly は補機電力を含まない ★★★
function propulsion_consumption_wh = calculateConsumptionAtSpeed_PropulsionOnly(speed_kmh, current_distance_km, route_table, vehicle, g, step_minutes)
    v_ms = speed_kmh / 3.6;
    if speed_kmh <= 0
        propulsion_consumption_wh = 0; 
        return;
    end

    distance_moved_m = v_ms * (step_minutes * 60);
    start_elev = interp1(route_table.distance_km, route_table.elevation_m, current_distance_km, 'linear', 'extrap');
    end_elev = interp1(route_table.distance_km, route_table.elevation_m, current_distance_km + (distance_moved_m/1000), 'linear', 'extrap');
    gradient = (end_elev - start_elev) / (distance_moved_m + 1e-6);
    F_air = 0.5 * vehicle.rho * vehicle.Cd * vehicle.A * v_ms^2;
    F_roll = vehicle.Crr * vehicle.mass * g * cos(atan(gradient));
    F_grad = vehicle.mass * g * sin(atan(gradient));
    total_force = F_air + F_roll + F_grad;
    if total_force < 0, total_force = 0; end
    P_motor_out = total_force * v_ms;
    required_torque = total_force * vehicle.wheel_radius;
    motor_rpm = (v_ms / (2 * pi * vehicle.wheel_radius)) * 60;
    motor_current = required_torque / vehicle.K_t;
    P_copper_loss = motor_current^2 * vehicle.R_coil;
    P_iron_loss = vehicle.K_iron * motor_rpm^2;
    P_mech_loss = vehicle.P_mech_loss;
    P_motor_in = P_motor_out + P_copper_loss + P_iron_loss + P_mech_loss;
    P_inverter_in = P_motor_in / vehicle.eta_inverter;
    propulsion_consumption_wh = P_inverter_in * (step_minutes / 60);
end

% --- ★★★ v20.0 変更点: calculateConsumptionAtSpeed は補機電力を含まない走行消費のみを返すように変更 ★★★
function consumption_wh = calculateConsumptionAtSpeed(speed_kmh, current_distance_km, route_table, vehicle, g, step_minutes)
    % この関数は、指定された速度で走行した場合の「走行消費エネルギー（補機電力を含まない）」を返す
    % 補機電力は呼び出し元で別途加算される
    consumption_wh = calculateConsumptionAtSpeed_PropulsionOnly(speed_kmh, current_distance_km, route_table, vehicle, g, step_minutes);
end

% --- ★★★ 追加された関数: apply_charge_limit ★★★
function [new_battery_wh, charge_loss_wh] = apply_charge_limit(current_battery_wh, generated_wh, battery_capacity_wh, charge_limit_percent)
    charge_loss_wh = 0;
    potential_new_battery_wh = current_battery_wh + generated_wh;
    
    max_charge_wh = battery_capacity_wh * charge_limit_percent;
    
    if potential_new_battery_wh > max_charge_wh
        charge_loss_wh = potential_new_battery_wh - max_charge_wh;
        new_battery_wh = max_charge_wh;
    else
        new_battery_wh = potential_new_battery_wh;
    end
    
    % バッテリー残量が負にならないようにする
    if new_battery_wh < 0
        new_battery_wh = 0;
    end
end

% (その他のローカル関数はv19.2から変更なし)
function total_gen = predict_total_generation(X_hours, start_date, solar_data, cp_dist)
    total_gen = 0;
    mock_dist = 0;
    mock_speed = 70; 
    
    RACE_DURATION_DAYS = ceil(X_hours / 9);
    total_hours_predicted = 0;
    
    for day = 1:RACE_DURATION_DAYS
        day_start_time = dateshift(start_date, 'start', 'day') + days(day-1);
        total_gen = total_gen + get_charge_generation(day_start_time + hours(6) + minutes(20), day_start_time + hours(8), mock_dist, solar_data, cp_dist);
        for h = 8:16
            if total_hours_predicted >= X_hours, break; end
            total_gen = total_gen + get_hourly_generation(day_start_time + hours(h), mock_dist, solar_data, cp_dist);
            mock_dist = mock_dist + mock_speed;
            total_hours_predicted = total_hours_predicted + 1;
        end
        total_gen = total_gen + get_charge_generation(day_start_time + hours(17) + minutes(10), day_start_time + hours(19) + minutes(10), mock_dist, solar_data, cp_dist);
        if total_hours_predicted >= X_hours, break; end
    end
end

function hourly_gen = get_hourly_generation(time, dist, solar_data, cp_dist)
    hourly_gen = 0;
    for m = 0:10:50
        t = time + minutes(m);
        hourly_gen = hourly_gen + calculateGenerationAtLocation(solar_data, cp_dist, dist, t, 10);
    end
end

function charge_gen = get_charge_generation(start_t, end_t, dist, solar_data, cp_dist)
    charge_gen = 0;
    for t = start_t:minutes(10):end_t-minutes(10)
        charge_gen = charge_gen + calculateGenerationAtLocation(solar_data, cp_dist, dist, t, 10);
    end
end

function generation_wh = calculateGenerationAtLocation(cp_solar_data, cp_distances, current_distance_km, current_time, step_minutes)
    idx_before = find(cp_distances <= current_distance_km, 1, 'last');
    idx_after = find(cp_distances >= current_distance_km, 1, 'first');
    if isempty(idx_before), idx_before = 1; end
    if isempty(idx_after), idx_after = length(cp_distances); end
    if idx_before == idx_after
        weight_before = 1.0; weight_after = 0.0;
    else
        total_dist = cp_distances(idx_after) - cp_distances(idx_before);
        if total_dist > 0
            weight_after = (current_distance_km - cp_distances(idx_before)) / total_dist;
            weight_before = 1.0 - weight_after;
        else
            weight_before = 1.0; weight_after = 0.0;
        end
    end
    gen_before = interp1(cp_solar_data{idx_before}.DateTime, cp_solar_data{idx_before}.Power_Wh_per_hour, current_time, 'nearest', 'extrap');
    gen_after = interp1(cp_solar_data{idx_after}.DateTime, cp_solar_data{idx_after}.Power_Wh_per_hour, current_time, 'nearest', 'extrap');
    generation_wh = max(0, weight_before * gen_before + weight_after * gen_after) * (step_minutes/60);
end