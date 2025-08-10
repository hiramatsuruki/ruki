%% ソーラーカー動的エネルギーマネジメントシステム（v9.3: mghベース物理モデル版）
%
% 概要: ユーザー提案に基づき、消費電力計算の物理モデルを根本から再設計。
%       従来の「力ベース」から、「位置エネルギー(mgh)ベース」の計算ロジックに
%       全面的に書き換えた。これにより、思考プロセスとコードの一致性を高める。
%       レース戦略は最も安定している「動的日割り予算戦略」を維持。

%% 0. 環境初期化
clear; clc; close all;
fprintf('=== ソーラーカー動的エネマネシステム（v9.3: mghベース物理モデル版） ===\n');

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
fprintf('戦略: 動的日割り予算戦略 (mghベース物理モデル)\n');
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
cp_names = {'st', 'cp1', 'cp2', 'cp3', 'cp4', 'cp5', 'cp6', 'cp7', 'cp8', 'cp9', 'go'};
cp_solar_data = cell(length(cp_names), 1);
for i = 1:length(cp_names)
    filename = sprintf('solar_power_data_20250824_0829_sample_%s.csv', cp_names{i});
    solar_table = readtable(filename);
    solar_table.Properties.VariableNames = {'DateTime', 'Power_W'};
    if iscell(solar_table.DateTime), solar_table.DateTime = datetime(solar_table.DateTime, 'InputFormat', 'yyyy/MM/dd HH:mm'); end
    solar_table.Power_Wh_per_step = solar_table.Power_W * (SIM_STEP_MINUTES/60);
    cp_solar_data{i} = solar_table;
end
fprintf('データ読み込み完了\n');

%% 3. 動的エネルギー管理シミュレーション (動的日割り予算戦略)
fprintf('\nStep 3 & 4: 動的エネマネシミュレーション開始\n');

sim_results = table();
current_battery_wh = BATTERY_CAPACITY_WH;
current_distance_km = 0;
cp_passed_flags = false(size(cp_distances));
cp_stop_timer_minutes = 0;

goal_reached = false;
goal_time = NaT;
final_battery_at_goal = 0;

daily_battery_consumption_target_wh = 0;
cumulative_battery_consumption_wh = 0;
is_leaving_cp = false;

sim_timeline_end = dateshift(RACE_DATETIME_START, 'start', 'day') + days(RACE_DURATION_DAYS-1) + hours(19) + minutes(10);
sim_timeline = datetime(2025,8,24,6,20,0):minutes(SIM_STEP_MINUTES):sim_timeline_end;

for i = 1:length(sim_timeline)
    current_time = sim_timeline(i);
    
    h = hour(current_time); m = minute(current_time);
    is_race_time = (h >= 8 && h < 17);
    is_morning_charge = (h == 6 && m >= 20) || (h == 7);
    is_evening_charge = (h >= 17 && h < 19) || (h == 19 && m < 10);
    
    if cp_stop_timer_minutes > 0
        cp_stop_timer_minutes = cp_stop_timer_minutes - SIM_STEP_MINUTES;
        if cp_stop_timer_minutes <= 0, is_leaving_cp = true; end
    end
    
    if (h == 8 && m == 0) || is_leaving_cp
        day_of_race = floor(days(current_time - RACE_DATETIME_START)) + 1;
        remaining_days = RACE_DURATION_DAYS - day_of_race + 1;
        if remaining_days <= 0, remaining_days = 1; end
        
        daily_battery_consumption_target_wh = current_battery_wh / remaining_days;
        cumulative_battery_consumption_wh = 0;
        
        if is_leaving_cp
            fprintf('  >> %s: CP出発。戦略をリセットします。\n', datestr(current_time, 'HH:MM'));
            is_leaving_cp = false;
        else
            fprintf('--- Day %d (残り%d日) --- \n', day_of_race, remaining_days);
        end
        fprintf('新しい目標バッテリー消費量: %.1f Wh/day\n', daily_battery_consumption_target_wh);
    end
    
    step_generation_wh = 0;
    if is_race_time || is_morning_charge || is_evening_charge
        step_generation_wh = calculateGenerationAtLocation(cp_solar_data, cp_distances, current_distance_km, current_time, SIM_STEP_MINUTES);
    end

    step_consumption_wh = 0;
    actual_speed_kmh = 0;
    strategy_state = "充電/待機";
    
    if is_race_time
        if cp_stop_timer_minutes > 0
            strategy_state = "CP停止中";
            current_battery_wh = min(BATTERY_CAPACITY_WH, current_battery_wh + step_generation_wh);
        else
            strategy_state = "日割予算走行";
            day_end_time = dateshift(current_time, 'start', 'day') + hours(17);
            remaining_race_minutes_today = max(0, (datenum(day_end_time) - datenum(current_time)) * 24 * 60);
            remaining_battery_budget_wh = daily_battery_consumption_target_wh - cumulative_battery_consumption_wh;
            
            step_battery_budget_wh = 0;
            if remaining_race_minutes_today > 0
                step_battery_budget_wh = (remaining_battery_budget_wh / remaining_race_minutes_today) * SIM_STEP_MINUTES;
            end
            available_energy_wh = max(0, step_battery_budget_wh) + step_generation_wh;
            
            [actual_speed_kmh, step_consumption_wh] = calculateOptimalSpeed(available_energy_wh, current_distance_km, route_table, vehicle, g, SIM_STEP_MINUTES);
            
            battery_draw_wh = step_consumption_wh - step_generation_wh;
            current_battery_wh = current_battery_wh - battery_draw_wh;
            cumulative_battery_consumption_wh = cumulative_battery_consumption_wh + battery_draw_wh;
            
            distance_moved = actual_speed_kmh * (SIM_STEP_MINUTES / 60);
            prev_distance_km = current_distance_km;
            current_distance_km = current_distance_km + distance_moved;
            
            if current_distance_km >= GOAL_DISTANCE_KM && ~goal_reached
                goal_reached = true;
                overshoot_km = current_distance_km - GOAL_DISTANCE_KM;
                time_to_overshoot_min = (overshoot_km / actual_speed_kmh) * 60;
                goal_time = current_time - minutes(time_to_overshoot_min);
                time_ratio = (SIM_STEP_MINUTES - time_to_overshoot_min) / SIM_STEP_MINUTES;
                battery_draw_to_goal = battery_draw_wh * time_ratio;
                battery_at_previous_step = current_battery_wh + battery_draw_wh;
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
        current_battery_wh = min(BATTERY_CAPACITY_WH, current_battery_wh + step_generation_wh);
    end
    
    new_row = {current_time, current_battery_wh, current_distance_km, actual_speed_kmh, step_generation_wh, step_consumption_wh, strategy_state};
    sim_results = [sim_results; new_row];
    
    if (h == 16 && m == 50)
        fprintf('--- Day End Summary ---\n');
        fprintf('目標バッテリー消費: %.1f Wh, 実績バッテリー消費: %.1f Wh\n', daily_battery_consumption_target_wh, cumulative_battery_consumption_wh);
    end
    
    if mod(minute(current_time), 60) == 0 && (is_race_time || (h==8 && m==0))
        fprintf('%s | %-12s | 発電: %5.1f | 消費: %5.1f | 速度: %5.1f | 距離: %6.1f | 残量: %.1f\n', ...
                datestr(current_time, 'mm/dd HH:MM'), strategy_state, step_generation_wh, step_consumption_wh, actual_speed_kmh, current_distance_km, current_battery_wh);
    end
    
    if goal_reached, break; end
end
sim_results.Properties.VariableNames = {'Time', 'Battery_Wh', 'Distance_km', 'Speed_kmh', 'Generation_Wh', 'Consumption_Wh', 'Event'};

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

%% 5. 結果可視化
fprintf('\nStep 5: 結果グラフを作成中...\n');
figure('Name', 'ソーラーカーレース シミュレーション結果 (v9.3)', 'Position', [100, 100, 1600, 700]);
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
title(sprintf('バッテリー残量推移（%d日間・mghベースモデル）', RACE_DURATION_DAYS), 'FontSize', 16);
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

% --- ★★★ v9.3 全面改訂: mgh（位置エネルギー）ベースの消費電力計算 ★★★ ---
function consumption_wh = calculateConsumptionAtSpeed(speed_kmh, current_distance_km, route_table, vehicle, g, step_minutes)
    v_ms = speed_kmh / 3.6;
    P_aux_wh = vehicle.P_aux_w * (step_minutes / 60);

    if speed_kmh <= 0
        consumption_wh = P_aux_wh;
        return;
    end
    
    % --- Step 1: 走行抵抗（空気抵抗＋転がり抵抗）によるエネルギー消費を計算 ---
    % 走行抵抗力（勾配はゼロとして計算）
    F_air = 0.5 * vehicle.rho * vehicle.Cd * vehicle.A * v_ms^2;
    F_roll = vehicle.Crr * vehicle.mass * g; % cos(atan(gradient))は1と近似
    F_driving_resistance = F_air + F_roll;
    
    % 走行抵抗に打ち勝つためのモーター出力と、それに伴うモーター損失を計算
    required_torque = F_driving_resistance * vehicle.wheel_radius;
    P_motor_out_driving = F_driving_resistance * v_ms;
    motor_rpm = (v_ms / (2 * pi * vehicle.wheel_radius)) * 60;
    motor_current = required_torque / vehicle.K_t;
    P_copper_loss = motor_current^2 * vehicle.R_coil;
    P_iron_loss = vehicle.K_iron * motor_rpm^2;
    P_mech_loss = vehicle.P_mech_loss;
    
    P_motor_in_driving = P_motor_out_driving + P_copper_loss + P_iron_loss + P_mech_loss;
    P_inverter_in_driving = P_motor_in_driving / vehicle.eta_inverter;
    
    % 走行抵抗によるエネルギー消費 [Wh]
    driving_consumption_wh = P_inverter_in_driving * (step_minutes / 60);

    % --- Step 2 & 3: 位置エネルギーの変化量を計算し、Whに変換 ---
    distance_moved_m = v_ms * (step_minutes * 60);
    start_elev = interp1(route_table.distance_km, route_table.elevation_m, current_distance_km, 'linear', 'extrap');
    end_elev = interp1(route_table.distance_km, route_table.elevation_m, current_distance_km + (distance_moved_m/1000), 'linear', 'extrap');
    
    elevation_change_m = end_elev - start_elev;
    
    % 位置エネルギーの変化量 [Joule]
    potential_energy_joules = vehicle.mass * g * elevation_change_m;
    
    % 位置エネルギーをWhに変換 (1 Wh = 3600 J)
    potential_energy_wh = potential_energy_joules / 3600;
    
    % 上り坂の場合のみエネルギーを加算（回生は考慮しない）
    if potential_energy_wh < 0
        potential_energy_wh = 0;
    end

    % --- Step 4: 総消費エネルギーを合算 ---
    % (走行抵抗消費) + (位置エネルギー消費) + (補機消費)
    consumption_wh = driving_consumption_wh + potential_energy_wh + P_aux_wh;
end