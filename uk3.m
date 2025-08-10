%% ソーラーカー動的エネルギーマネジメントシステム（v11.2: 過充電防止・日別最適戦略モデル）
%
% 概要: v11.1の最適化戦略をベースに、バッテリーの物理的制約をより厳密にモデル化。
%       バッテリーが満タン(3500Wh)の場合、それ以上の発電エネルギーは「充電ロス」
%       として記録し、過充電を防ぐロジックを導入。結果テーブルにもロス量を表示する。

%% 0. 環境初期化
clear; clc; close all;
fprintf('=== ソーラーカー動的エネマネシステム（v11.2: 過充電防止機能付き） ===\n');

%% 1. 基本パラメータ設定
prompt = {'総走行時間（9の倍数で入力してください。例: 45, 54）:'};
dlgtitle = '総走行時間 設定';
dims = [1 60];
definput = {'45'};
total_driving_hours = [];
while isempty(total_driving_hours)
    answer = inputdlg(prompt, dlgtitle, dims, definput);
    if isempty(answer), fprintf('シミュレーションがキャンセルされました。\n'); return; end
    num_hours = str2double(answer{1});
    if ~isnan(num_hours) && num_hours > 0 && mod(num_hours, 9) == 0
        total_driving_hours = num_hours;
    else
        warndlg('無効な入力です。9の倍率である正の整数を入力してください（例: 45, 54）。', '入力エラー');
    end
end
RACE_DURATION_DAYS = total_driving_hours / 9;

GOAL_DISTANCE_KM = 3022;
RACE_DATETIME_START = datetime(2025,8,24,8,0,0);
SIM_STEP_MINUTES = 10;

fprintf('\n=== レース計画設定 ===\n');
fprintf('総走行時間: %d時間 (%d日間)\n', total_driving_hours, RACE_DURATION_DAYS);
fprintf('戦略: 日別最適戦略 自動立案モデル (過充電防止機能付き)\n');
fprintf('目標: %.0fkm完走\n', GOAL_DISTANCE_KM);

BATTERY_CAPACITY_WH = 3500.0;
vehicle = struct();
vehicle.A = 0.8536; vehicle.Cd = 0.09; vehicle.mass = 210; vehicle.Crr = 0.003;
vehicle.rho = 1.1075; vehicle.eta_inverter = 0.98; vehicle.P_aux_w = 10;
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
    filename = sprintf('%s.csv', cp_suffixes{i});
    try
        solar_table = readtable(filename);
        if ismember('PowerOutput_W', solar_table.Properties.VariableNames)
            solar_table.Properties.VariableNames{'PowerOutput_W'} = 'Power_W';
        end
        if iscell(solar_table.DateTime), solar_table.DateTime = datetime(solar_table.DateTime, 'InputFormat', 'yyyy/MM/dd HH:mm'); end
        solar_table.Power_Wh_per_step = solar_table.Power_W * (SIM_STEP_MINUTES/60);
        cp_solar_data{i} = solar_table;
    catch ME
        fprintf('エラー: ファイル "%s" が見つからないか、形式が正しくありません。\n', filename);
        fprintf('エラーメッセージ: %s\n', ME.message);
        return;
    end
end
fprintf('データ読み込み完了\n');

%% 3. シミュレーション
fprintf('\nStep 3 & 4: シミュレーション開始\n');

% --- ★★★ v11.2 変更点: 結果テーブルに充電ロス列を追加 ★★★ ---
sim_results = table('Size',[0 8], 'VariableTypes', {'datetime', 'double', 'double', 'double', 'double', 'double', 'double', 'string'}, ...
                    'VariableNames', {'Time', 'Battery_Wh', 'Distance_km', 'Speed_kmh', 'Generation_Wh', 'Consumption_Wh', 'ChargeLoss_Wh', 'Event'});

current_battery_wh = BATTERY_CAPACITY_WH;
current_distance_km = 0;
cp_passed_flags = false(size(cp_distances));
cp_stop_timer_minutes = 0;

goal_reached = false;
goal_time = NaT;
final_battery_at_goal = 0;

daily_target_speed_kmh = 0;

sim_timeline_end = dateshift(RACE_DATETIME_START, 'start', 'day') + days(RACE_DURATION_DAYS-1) + hours(19) + minutes(10);
sim_timeline = datetime(2025,8,24,6,20,0):minutes(SIM_STEP_MINUTES):sim_timeline_end;

for i = 1:length(sim_timeline)
    current_time = sim_timeline(i);
    
    h = hour(current_time); m = minute(current_time);
    is_race_time = (h >= 8 && h < 17);
    is_morning_charge = (h == 6 && m >= 20) || (h == 7);
    is_evening_charge = (h >= 17 && h < 19) || (h == 19 && m < 10);
    
    if h == 8 && m == 0
        day_of_race = floor(days(current_time - RACE_DATETIME_START)) + 1;
        fprintf('--- Day %d --- \n', day_of_race);
        predicted_daily_gen_wh = predict_daily_generation(current_time, current_distance_km, SIM_STEP_MINUTES, cp_solar_data, cp_distances, route_table, vehicle, g);
        remaining_days = RACE_DURATION_DAYS - day_of_race + 1;
        if remaining_days <= 0, remaining_days = 1; end
        daily_battery_budget_wh = current_battery_wh / remaining_days;
        total_daily_energy_budget = predicted_daily_gen_wh + daily_battery_budget_wh;
        optimal_speed_for_the_day = find_optimal_daily_speed(total_daily_energy_budget, current_time, current_distance_km, route_table, vehicle, g, SIM_STEP_MINUTES);
        daily_target_speed_kmh = optimal_speed_for_the_day;
        fprintf('本日の発電量予測: %.1f Wh\n', predicted_daily_gen_wh);
        fprintf('本日のバッテリー予算: %.1f Wh\n', daily_battery_budget_wh);
        fprintf('★★ 本日の目標平均速度: %.1f km/h ★★\n', daily_target_speed_kmh);
    end
    
    step_generation_wh = 0;
    if is_race_time || is_morning_charge || is_evening_charge
        step_generation_wh = calculateGenerationAtLocation(cp_solar_data, cp_distances, current_distance_km, current_time, SIM_STEP_MINUTES);
    end

    step_consumption_wh = 0;
    actual_speed_kmh = 0;
    strategy_state = "充電/待機";
    charge_loss_wh = 0; % このステップでの充電ロスを初期化
    
    if is_race_time
        if cp_stop_timer_minutes > 0
            cp_stop_timer_minutes = cp_stop_timer_minutes - SIM_STEP_MINUTES;
            strategy_state = "CP停止中";
            % --- ★★★ v11.2 過充電防止ロジック ★★★
            potential_battery = current_battery_wh + step_generation_wh;
            if potential_battery > BATTERY_CAPACITY_WH
                charge_loss_wh = potential_battery - BATTERY_CAPACITY_WH;
                current_battery_wh = BATTERY_CAPACITY_WH;
            else
                current_battery_wh = potential_battery;
            end
        else
            consumption_at_target_speed = calculateConsumptionAtSpeed(daily_target_speed_kmh, current_distance_km, route_table, vehicle, g, SIM_STEP_MINUTES);
            battery_draw_wh = consumption_at_target_speed - step_generation_wh;
            
            if current_battery_wh >= battery_draw_wh
                actual_speed_kmh = daily_target_speed_kmh;
                step_consumption_wh = consumption_at_target_speed;
                % --- ★★★ v11.2 過充電防止ロジック ★★★
                potential_battery = current_battery_wh - battery_draw_wh;
                if potential_battery > BATTERY_CAPACITY_WH
                    charge_loss_wh = potential_battery - BATTERY_CAPACITY_WH;
                    current_battery_wh = BATTERY_CAPACITY_WH;
                else
                    current_battery_wh = potential_battery;
                end
                strategy_state = "最適速度走行";
            else
                actual_speed_kmh = 0;
                step_consumption_wh = vehicle.P_aux_w * (SIM_STEP_MINUTES/60);
                battery_draw_wh = step_consumption_wh - step_generation_wh;
                % --- ★★★ v11.2 過充電防止ロジック ★★★
                potential_battery = current_battery_wh - battery_draw_wh;
                 if potential_battery > BATTERY_CAPACITY_WH
                    charge_loss_wh = potential_battery - BATTERY_CAPACITY_WH;
                    current_battery_wh = BATTERY_CAPACITY_WH;
                else
                    current_battery_wh = potential_battery;
                end
                strategy_state = "バッテリー枯渇";
            end
            
            distance_moved = actual_speed_kmh * (SIM_STEP_MINUTES / 60);
            prev_distance_km = current_distance_km;
            current_distance_km = current_distance_km + distance_moved;
            
            if current_distance_km >= GOAL_DISTANCE_KM && ~goal_reached
                goal_reached = true;
                overshoot_km = current_distance_km - GOAL_DISTANCE_KM;
                time_to_overshoot_min = (overshoot_km / actual_speed_kmh) * 60;
                goal_time = current_time - minutes(time_to_overshoot_min);
                time_ratio = (SIM_STEP_MINUTES - time_to_overshoot_min) / SIM_STEP_MINUTES;
                battery_draw_to_goal = (step_consumption_wh - step_generation_wh) * time_ratio;
                battery_at_previous_step = current_battery_wh + (step_consumption_wh - step_generation_wh);
                final_battery_at_goal = battery_at_previous_step - battery_draw_to_goal;
                current_distance_km = GOAL_DISTANCE_KM;
                current_battery_wh = final_battery_at_goal;
                strategy_state = "GOAL!";
            end

            for cp_idx = 2:10
                if ~cp_passed_flags(cp_idx) && prev_distance_km < cp_distances(cp_idx) && current_distance_km >= cp_distances(cp_idx)
                    cp_passed_flags(cp_idx) = true;
                    cp_stop_timer_minutes = 30;
                    fprintf('  >> %s: CP%d (%.1f km) 到達！ 30分間停止します <<\n', datestr(current_time, 'mm/dd HH:MM'), cp_idx, cp_distances(cp_idx));
                    break;
                end
            end
        end
    else
        % --- ★★★ v11.2 過充電防止ロジック ★★★
        potential_battery = current_battery_wh + step_generation_wh;
        if potential_battery > BATTERY_CAPACITY_WH
            charge_loss_wh = potential_battery - BATTERY_CAPACITY_WH;
            current_battery_wh = BATTERY_CAPACITY_WH;
        else
            current_battery_wh = potential_battery;
        end
    end
    
    new_row = {current_time, current_battery_wh, current_distance_km, actual_speed_kmh, step_generation_wh, step_consumption_wh, charge_loss_wh, strategy_state};
    sim_results = [sim_results; new_row];
    
    if mod(minute(current_time), 60) == 0 && is_race_time
        fprintf('%s | %-16s | 発電: %5.1f | 消費: %5.1f | 速度: %5.1f | 距離: %6.1f | 残量: %.1f\n', ...
                datestr(current_time, 'mm/dd HH:MM'), strategy_state, step_generation_wh, step_consumption_wh, actual_speed_kmh, current_distance_km, current_battery_wh);
    end
    
    if goal_reached, break; end
end
sim_results.Properties.VariableNames = {'Time', 'Battery_Wh', 'Distance_km', 'Speed_kmh', 'Generation_Wh', 'Consumption_Wh', 'ChargeLoss_Wh', 'Event'};

fprintf('\n=== シミュレーション完了 ===\n');
if goal_reached
    fprintf('★★★★★★★★★★★★★★★★★★★★★★★★★★★★★★\n');
    fprintf('        祝！ %.0f km ゴールしました！\n', GOAL_DISTANCE_KM);
    fprintf('★★★★★★★★★★★★★★★★★★★★★★★★★★★★★★\n');
    fprintf('ゴール時刻: %s\n', datestr(goal_time, 'yyyy/mm/dd HH:MM:SS'));
    fprintf('ゴール時バッテリー残量: %.1f Wh\n', final_battery_at_goal);
else
    fprintf('シミュレーション期間内にゴールできませんでした。\n');
    fprintf('最終到達距離: %.1f km\n', current_distance_km);
    fprintf('最終バッテリー残量: %.1f Wh\n', current_battery_wh);
end
fprintf('総充電ロス（取りこぼし）: %.1f Wh\n', sum(sim_results.ChargeLoss_Wh));

%% 5. 結果可視化
fprintf('\nStep 5: 結果グラフを作成中...\n');
figure('Name', 'ソーラーカーレース シミュレーション結果 (v11.2)', 'Position', [100, 100, 1600, 700]);
hold on; grid on;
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
    xline(goal_time, 'r-', 'LineWidth', 2.5, 'DisplayName', sprintf('Goal: %s', datestr(goal_time, 'HH:MM')));
end
title(sprintf('バッテリー残量推移（%d日間・日別最適戦略・過充電防止）', RACE_DURATION_DAYS), 'FontSize', 16);
xlabel('日時', 'FontSize', 12);
ylabel('バッテリー残量 [Wh]', 'FontSize', 12);
ylim([0, BATTERY_CAPACITY_WH * 1.05]);
RACE_DATETIME_END = dateshift(RACE_DATETIME_START, 'start', 'day') + days(RACE_DURATION_DAYS-1) + hours(17);
xlim_end = RACE_DATETIME_END + hours(3);
if goal_reached, xlim_end = goal_time + hours(2); end
xlim([RACE_DATETIME_START - hours(2), xlim_end]);
legend('Location', 'southwest', 'FontSize', 10);
datetick('x', 'mm/dd HH:MM', 'keeplimits', 'keepticks');
xtickangle(30);
hold off;
fprintf('グラフ作成完了。\n');

%% 6. ローカル関数群
function daily_gen = predict_daily_generation(start_time, start_dist, step_min, solar_data, cp_dist, ~, ~, ~)
    mock_avg_speed = 70;
    daily_gen = 0;
    mock_dist = start_dist;
    day_timeline = start_time:minutes(step_min):(start_time + hours(9) - minutes(step_min));
    for t = day_timeline
        daily_gen = daily_gen + calculateGenerationAtLocation(solar_data, cp_dist, mock_dist, t, step_min);
        mock_dist = mock_dist + mock_avg_speed * (step_min / 60);
    end
end

function optimal_speed = find_optimal_daily_speed(energy_budget, start_time, start_dist, route_table, vehicle, g, step_min)
    target_func = @(v_kmh) simulate_day_consumption(v_kmh, start_time, start_dist, route_table, vehicle, g, step_min) - energy_budget;
    try
        optimal_speed = fzero(target_func, 70, optimset('Display', 'off'));
    catch
        if target_func(100) < 0, optimal_speed = 100;
        else, optimal_speed = 40;
        end
    end
    if optimal_speed < 0, optimal_speed = 0; end
end

function total_consumption = simulate_day_consumption(avg_speed_kmh, start_time, start_dist, route_table, vehicle, g, step_min)
    total_consumption = 0;
    mock_dist = start_dist;
    day_timeline = start_time:minutes(step_min):(start_time + hours(9) - minutes(step_min));
    for i = 1:length(day_timeline)
        consumption = calculateConsumptionAtSpeed(avg_speed_kmh, mock_dist, route_table, vehicle, g, step_min);
        total_consumption = total_consumption + consumption;
        mock_dist = mock_dist + avg_speed_kmh * (step_min / 60);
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
    gen_before = interp1(cp_solar_data{idx_before}.DateTime, cp_solar_data{idx_before}.Power_Wh_per_step, current_time, 'nearest', 'extrap');
    gen_after = interp1(cp_solar_data{idx_after}.DateTime, cp_solar_data{idx_after}.Power_Wh_per_step, current_time, 'nearest', 'extrap');
    generation_wh = max(0, weight_before * gen_before + weight_after * gen_after);
end

function [speed_kmh, consumption_wh] = calculateOptimalSpeed(available_energy_wh, current_distance_km, route_table, vehicle, g, step_minutes)
    if available_energy_wh <= vehicle.P_aux_w * (step_minutes/60)
        speed_kmh = 0; consumption_wh = vehicle.P_aux_w * (step_minutes/60); return;
    end
    consumption_func = @(v_ms) calculateConsumptionAtSpeed(v_ms * 3.6, current_distance_km, route_table, vehicle, g, step_minutes);
    target_func = @(v_ms) consumption_func(v_ms) - available_energy_wh;
    try
        v_ms_optimal = fzero(target_func, [0, 50], optimset('Display', 'off'));
    catch
        v_ms_optimal = 0;
    end
    if ~isreal(v_ms_optimal) || v_ms_optimal < 0, v_ms_optimal = 0; end
    speed_kmh = v_ms_optimal * 3.6;
    consumption_wh = consumption_func(v_ms_optimal);
end

function consumption_wh = calculateConsumptionAtSpeed(speed_kmh, current_distance_km, route_table, vehicle, g, step_minutes)
    v_ms = speed_kmh / 3.6;
    P_aux_wh = vehicle.P_aux_w * (step_minutes / 60);
    if speed_kmh <= 0
        consumption_wh = P_aux_wh; return;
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
    required_torque = total_force * vehicle.wheel_radius;
    P_motor_out = total_force * v_ms;
    motor_rpm = (v_ms / (2 * pi * vehicle.wheel_radius)) * 60;
    motor_current = required_torque / vehicle.K_t;
    P_copper_loss = motor_current^2 * vehicle.R_coil;
    P_iron_loss = vehicle.K_iron * motor_rpm^2;
    P_mech_loss = vehicle.P_mech_loss;
    P_motor_in = P_motor_out + P_copper_loss + P_iron_loss + P_mech_loss;
    P_inverter_in = P_motor_in / vehicle.eta_inverter;
    P_total = P_inverter_in + vehicle.P_aux_w;
    consumption_wh = P_total * (step_minutes / 60);
end