%% 最適ゴール日数探索システム（v28.0: CP充電対応・レース時間グラフ）
%
% 概要: 4.0～5.4日探索、CP30分充電、レース時間フォーカスグラフ

%% 0. 環境初期化
clear; clc; close all;
fprintf('=== 最適ゴール日数探索システム（v28.0） ===\n');

%% 1. 基本パラメータ設定
GOAL_DISTANCE_KM = 3022;
BATTERY_CAPACITY_WH = 3500.0;
BATTERY_CHARGE_LIMIT_WH = 3500.0;
BATTERY_MINIMUM_WH = 50.0;

% 太陽電池パラメータ
SOLAR_PANEL_AREA_M2 = 6.0;
SOLAR_CONVERSION_EFF = 0.254;
STEP_MINUTES = 10;

% CP設定
cp_distances_km = [0, 315, 583, 987, 1193, 1495, 1771, 2184, 2439, 2726, 3022];
cp_names = {'st', 'cp1', 'cp2', 'cp3', 'cp4', 'cp5', 'cp6', 'cp7', 'cp8', 'cp9', 'gl'};

% 車両パラメータ
vehicle = struct();
vehicle.A = 0.8536; vehicle.Cd = 0.09; vehicle.mass = 210; vehicle.fr = 0.003;
vehicle.rho = 1.1075; vehicle.eta_total = 0.90; vehicle.P_aux = 10;

fprintf('\n=== 4.0～5.4日探索戦略 ===\n');
fprintf('目標: %.0fkm完走\n', GOAL_DISTANCE_KM);
fprintf('バッテリー容量: %.0f Wh\n', BATTERY_CAPACITY_WH);

%% 2. データ読み込み
fprintf('\nStep 1: データ読み込み中...\n');

cp_solar_data = cell(length(cp_names), 1);
valid_cp_count = 0;
reference_date = [];

for i = 1:length(cp_names)
    filename = sprintf('%s.csv', cp_names{i});
    fprintf('--- %s.csv 読み込み中 ---\n', cp_names{i});
    
    try
        raw_data = readtable(filename);
        
        if width(raw_data) < 2
            fprintf('  ✗ 列数不足\n');
            continue;
        end
        
        corrected_data = table();
        corrected_data.Time = raw_data{:, 1};
        corrected_data.radiation = raw_data{:, 2};
        
        % 日時変換
        if iscell(corrected_data.Time)
            corrected_data.Time = datetime(corrected_data.Time, 'InputFormat', 'yyyy/M/d H:mm');
        elseif ischar(corrected_data.Time) || isstring(corrected_data.Time)
            corrected_data.Time = datetime(corrected_data.Time, 'InputFormat', 'yyyy/M/d H:mm');
        end
        
        % 基準日付設定
        if isempty(reference_date)
            reference_date = dateshift(min(corrected_data.Time), 'start', 'day');
            fprintf('  ✓ 基準日付設定: %s\n', datestr(reference_date, 'yyyy/mm/dd'));
        end
        
        % 発電量計算
        corrected_data.Generation_Wh_per_10min = corrected_data.radiation * ...
            SOLAR_PANEL_AREA_M2 * SOLAR_CONVERSION_EFF * (STEP_MINUTES / 60);
        
        cp_solar_data{i} = corrected_data;
        valid_cp_count = valid_cp_count + 1;
        
        fprintf('  ✓ データ点数: %d個\n', height(corrected_data));
        
    catch ME
        fprintf('  ✗ エラー: %s\n', ME.message);
    end
end

fprintf('\n有効CPデータ: %d/%d\n', valid_cp_count, length(cp_names));

%% 3. 固定時間軸設定
RACE_START_TIME = reference_date + hours(8);
RACE_MAX_END_TIME = reference_date + days(6) + hours(17);

fprintf('\n=== 固定時間軸設定 ===\n');
fprintf('レース開始: %s\n', datestr(RACE_START_TIME, 'yyyy/mm/dd HH:MM'));
fprintf('最大終了: %s\n', datestr(RACE_MAX_END_TIME, 'yyyy/mm/dd HH:MM'));

%% 4. 4.0～5.4日探索
fprintf('\nStep 2: 4.0～5.4日探索中...\n');

min_days = 4.0;
max_days = 5.4;
day_step = 0.1;
optimal_days = -1;
min_excess_energy = inf;

fprintf('\n日数 | X日発電量 | 総エネルギー | 1日予算 | 推定距離 | 判定\n');
fprintf('----------------------------------------------------------\n');

for test_days = min_days:day_step:max_days
    % X日間分の発電量計算
    x_day_generation = calculate_x_day_generation(test_days, RACE_START_TIME, ...
        cp_solar_data, cp_distances_km);
    
    % 総利用可能エネルギー
    total_available_energy = BATTERY_CAPACITY_WH + x_day_generation;
    
    % 1日エネルギー予算
    daily_energy_budget = total_available_energy / test_days;
    hourly_energy_budget = daily_energy_budget / 9;  % 9時間/日
    
    % 簡易走行可能距離推定
    estimated_distance = estimate_total_distance(hourly_energy_budget, test_days, vehicle);
    
    fprintf('%.1f | %7.0f | %8.0f | %6.0f | %8.0f | ', ...
        test_days, x_day_generation, total_available_energy, daily_energy_budget, estimated_distance);
    
    if estimated_distance >= GOAL_DISTANCE_KM
        excess_energy = estimated_distance - GOAL_DISTANCE_KM;
        if excess_energy < min_excess_energy
            min_excess_energy = excess_energy;
            optimal_days = test_days;
        end
        fprintf('✓ ゴール可能\n');
        break;  % 最初にゴール可能な日数で停止
    else
        fprintf('✗ 距離不足\n');
    end
end

if optimal_days == -1
    fprintf('\n⚠️ 警告: 4.0～5.4日でゴール不可能。5.4日で実行します。\n');
    optimal_days = 5.4;
end

fprintf('\n★ 最適ゴール日数: %.1f日 ★\n', optimal_days);

%% 5. 最適日数での詳細シミュレーション
fprintf('\nStep 3: 最適日数(%.1f日)での詳細シミュレーション実行中...\n', optimal_days);

optimal_generation = calculate_x_day_generation(optimal_days, RACE_START_TIME, ...
    cp_solar_data, cp_distances_km);
optimal_total_energy = BATTERY_CAPACITY_WH + optimal_generation;
optimal_daily_budget = optimal_total_energy / optimal_days;
optimal_hourly_budget = optimal_daily_budget / 9;

fprintf('最適発電量(%.1f日間): %.0f Wh\n', optimal_days, optimal_generation);
fprintf('総利用可能エネルギー: %.0f Wh\n', optimal_total_energy);
fprintf('1時間エネルギー予算: %.0f Wh\n', optimal_hourly_budget);

% CP充電対応詳細シミュレーション実行
sim_results = run_cp_charging_simulation(optimal_days, BATTERY_CAPACITY_WH, ...
    optimal_hourly_budget, vehicle, cp_solar_data, cp_distances_km, GOAL_DISTANCE_KM, ...
    RACE_START_TIME, BATTERY_CHARGE_LIMIT_WH, BATTERY_MINIMUM_WH);

%% 6. 結果表示
final_row = sim_results(end,:);
goal_reached = final_row.Distance_km >= GOAL_DISTANCE_KM;

fprintf('\n=== シミュレーション完了 ===\n');
if goal_reached
    fprintf('★★★ %.0fkm ゴール達成！ ★★★\n', GOAL_DISTANCE_KM);
    fprintf('ゴール時刻: %s\n', datestr(final_row.Time, 'yyyy/mm/dd HH:MM'));
    fprintf('ゴール時バッテリー残量: %.0f Wh\n', final_row.Battery_Wh);
else
    fprintf('最終到達距離: %.0f km\n', final_row.Distance_km);
    fprintf('最終バッテリー残量: %.0f Wh\n', final_row.Battery_Wh);
end

% 各日の各時間ごとの詳細データ表示
display_daily_detailed_data(sim_results, optimal_days);

% レース時間フォーカスグラフ生成
create_race_focused_visualization(sim_results, optimal_days, BATTERY_CAPACITY_WH, RACE_START_TIME, goal_reached);

%% 7. 関数群

function x_day_generation = calculate_x_day_generation(target_days, race_start, cp_solar_data, cp_distances)
    race_end = race_start + days(target_days);
    total_generation = 0;
    
    valid_cp_count = 0;
    cp_total = 0;
    
    for cp_idx = 1:length(cp_solar_data)
        if ~isempty(cp_solar_data{cp_idx})
            time_mask = cp_solar_data{cp_idx}.Time >= race_start & ...
                       cp_solar_data{cp_idx}.Time <= race_end;
            
            if any(time_mask)
                cp_generation = sum(cp_solar_data{cp_idx}.Generation_Wh_per_10min(time_mask));
                cp_total = cp_total + cp_generation;
                valid_cp_count = valid_cp_count + 1;
            end
        end
    end
    
    if valid_cp_count > 0
        x_day_generation = cp_total / valid_cp_count;
    else
        x_day_generation = 0;
    end
end

function estimated_distance = estimate_total_distance(hourly_energy_budget, total_days, vehicle)
    total_hours = total_days * 9;
    estimated_speed = calculate_speed_from_energy_simple(hourly_energy_budget, vehicle);
    estimated_distance = estimated_speed * total_hours;
end

function speed_kmh = calculate_speed_from_energy_simple(energy_budget_wh, vehicle)
    energy_for_movement = energy_budget_wh - vehicle.P_aux;
    
    if energy_for_movement <= 0
        speed_kmh = 0;
        return;
    end
    
    for test_speed = 40:5:120
        speed_ms = test_speed / 3.6;
        F_air = 0.5 * vehicle.rho * vehicle.Cd * vehicle.A * speed_ms^2;
        F_rolling = vehicle.fr * vehicle.mass * 9.81;
        P_mech = (F_air + F_rolling) * speed_ms;
        P_total = P_mech / vehicle.eta_total;
        
        if P_total >= energy_for_movement
            speed_kmh = test_speed;
            return;
        end
    end
    
    speed_kmh = 120;
end

function sim_results = run_cp_charging_simulation(optimal_days, battery_capacity, hourly_budget, ...
    vehicle, cp_solar_data, cp_distances, goal_distance, race_start, charge_limit, battery_minimum)
    
    sim_results = table();
    current_battery = battery_capacity;
    current_distance = 0;
    current_cp_index = 1;  % 現在のCP位置追跡
    
    race_days = ceil(optimal_days);
    
    for day = 1:race_days
        if current_distance >= goal_distance, break; end
        
        day_start = dateshift(race_start, 'start', 'day') + days(day-1);
        
        % 朝充電 (6:20-8:00)
        if day > 1
            morning_generation = get_period_generation_simple(day_start + hours(6) + minutes(20), ...
                day_start + hours(8), current_distance, cp_solar_data, cp_distances);
            current_battery = min(current_battery + morning_generation, charge_limit);
            
            new_row = {day_start + hours(8), current_battery, current_distance, 0, morning_generation, 0, get_current_radiation(day_start + hours(8), current_distance, cp_solar_data, cp_distances), 'Morning'};
            sim_results = [sim_results; new_row];
        end
        
        % レース時間 (8:00-17:00)
        for hour = 8:16
            if current_distance >= goal_distance, break; end
            
            current_time = day_start + hours(hour);
            
            % 1時間の発電量と日射量
            hourly_generation = get_hourly_generation_simple(current_time, current_distance, cp_solar_data, cp_distances);
            hourly_radiation = get_current_radiation(current_time, current_distance, cp_solar_data, cp_distances);
            
            % 利用可能エネルギー
            available_energy = hourly_budget + hourly_generation;
            
            % 最適速度計算
            target_speed = calculate_speed_from_energy_detailed(available_energy, vehicle);
            energy_consumption = calculate_consumption_from_speed(target_speed, vehicle);
            
            % バッテリー制約チェック
            net_energy_change = hourly_generation - energy_consumption;
            
            if current_battery + net_energy_change < battery_minimum
                target_speed = calculate_safe_speed(current_battery, hourly_generation, vehicle, battery_minimum);
                energy_consumption = calculate_consumption_from_speed(target_speed, vehicle);
            elseif current_battery + net_energy_change > charge_limit
                target_speed = min(120, target_speed * 1.2);
                energy_consumption = calculate_consumption_from_speed(target_speed, vehicle);
            end
            
            % 距離更新前のCP到達チェック
            new_distance = current_distance + target_speed;
            
            % CP到達判定と30分充電処理
            [cp_reached, cp_charging_time, cp_generation] = check_cp_arrival(current_distance, new_distance, ...
                current_cp_index, cp_distances, current_time, cp_solar_data);
            
            if cp_reached
                % CP到達時は30分充電のみ（消費なし）
                current_battery = min(current_battery + cp_generation, charge_limit);
                current_distance = new_distance;
                current_cp_index = current_cp_index + 1;
                
                new_row = {current_time, current_battery, current_distance, 0, cp_generation, 0, hourly_radiation, sprintf('CP%d充電', current_cp_index-1)};
                sim_results = [sim_results; new_row];
            else
                % 通常走行
                current_battery = current_battery - energy_consumption + hourly_generation;
                current_battery = max(0, min(current_battery, charge_limit));
                current_distance = new_distance;
                
                new_row = {current_time, current_battery, current_distance, target_speed, hourly_generation, energy_consumption, hourly_radiation, 'Race'};
                sim_results = [sim_results; new_row];
            end
            
            if current_distance >= goal_distance, break; end
        end
        
        % 夕方充電 (17:00-19:10)
        evening_generation = get_period_generation_simple(day_start + hours(17), ...
            day_start + hours(19) + minutes(10), current_distance, cp_solar_data, cp_distances);
        current_battery = min(current_battery + evening_generation, charge_limit);
        
        evening_radiation = get_current_radiation(day_start + hours(18), current_distance, cp_solar_data, cp_distances);
        new_row = {day_start + hours(19) + minutes(10), current_battery, current_distance, 0, evening_generation, 0, evening_radiation, 'Evening'};
        sim_results = [sim_results; new_row];
        
        if current_distance >= goal_distance, break; end
    end
    
    sim_results.Properties.VariableNames = {'Time', 'Battery_Wh', 'Distance_km', 'Speed_kmh', 'Generation_Wh', 'Consumption_Wh', 'Radiation_W_m2', 'Phase'};
end

function [cp_reached, charging_time, cp_generation] = check_cp_arrival(prev_distance, new_distance, cp_index, cp_distances, current_time, cp_solar_data)
    cp_reached = false;
    charging_time = 0;
    cp_generation = 0;
    
    if cp_index <= length(cp_distances)
        cp_distance = cp_distances(cp_index);
        
        if prev_distance < cp_distance && new_distance >= cp_distance
            cp_reached = true;
            charging_time = 30;  % 30分充電
            
            % 30分間の発電量計算
            for t = 0:10:20  % 30分間を10分間隔で計算
                charge_time = current_time + minutes(t);
                gen_10min = interpolate_generation_simple(charge_time, cp_distance, cp_solar_data, cp_distances);
                cp_generation = cp_generation + gen_10min;
            end
        end
    end
end

function radiation = get_current_radiation(time, distance_km, cp_solar_data, cp_distances)
    % 現在位置の日射量取得
    idx_before = find(cp_distances <= distance_km, 1, 'last');
    idx_after = find(cp_distances >= distance_km, 1, 'first');
    
    if isempty(idx_before), idx_before = 1; end
    if isempty(idx_after), idx_after = length(cp_distances); end
    
    radiation_before = 0;
    radiation_after = 0;
    
    if ~isempty(cp_solar_data{idx_before})
        radiation_before = interp1(cp_solar_data{idx_before}.Time, cp_solar_data{idx_before}.radiation, time, 'nearest', 'extrap');
        if isnan(radiation_before), radiation_before = 0; end
    end
    
    if ~isempty(cp_solar_data{idx_after})
        radiation_after = interp1(cp_solar_data{idx_after}.Time, cp_solar_data{idx_after}.radiation, time, 'nearest', 'extrap');
        if isnan(radiation_after), radiation_after = 0; end
    end
    
    if idx_before == idx_after
        radiation = radiation_before;
    else
        total_dist = cp_distances(idx_after) - cp_distances(idx_before);
        if total_dist > 0
            weight_after = (distance_km - cp_distances(idx_before)) / total_dist;
            weight_before = 1.0 - weight_after;
            radiation = weight_before * radiation_before + weight_after * radiation_after;
        else
            radiation = radiation_before;
        end
    end
    
    radiation = max(0, radiation);
end

function generation = get_hourly_generation_simple(time, distance_km, cp_solar_data, cp_distances)
    total_generation = 0;
    for i = 0:5
        t = time + minutes(i * 10);
        gen_10min = interpolate_generation_simple(t, distance_km, cp_solar_data, cp_distances);
        total_generation = total_generation + gen_10min;
    end
    generation = total_generation;
end

function generation = get_period_generation_simple(start_time, end_time, distance_km, cp_solar_data, cp_distances)
    total_generation = 0;
    for t = start_time:minutes(10):end_time-minutes(10)
        gen_10min = interpolate_generation_simple(t, distance_km, cp_solar_data, cp_distances);
        total_generation = total_generation + gen_10min;
    end
    generation = total_generation;
end

function generation = interpolate_generation_simple(time, distance_km, cp_solar_data, cp_distances)
    idx_before = find(cp_distances <= distance_km, 1, 'last');
    idx_after = find(cp_distances >= distance_km, 1, 'first');
    
    if isempty(idx_before), idx_before = 1; end
    if isempty(idx_after), idx_after = length(cp_distances); end
    
    if idx_before == idx_after
        weight_before = 1.0;
        weight_after = 0.0;
    else
        total_dist = cp_distances(idx_after) - cp_distances(idx_before);
        if total_dist > 0
            weight_after = (distance_km - cp_distances(idx_before)) / total_dist;
            weight_before = 1.0 - weight_after;
        else
            weight_before = 1.0;
            weight_after = 0.0;
        end
    end
    
    gen_before = 0;
    gen_after = 0;
    
    if ~isempty(cp_solar_data{idx_before})
        gen_before = interp1(cp_solar_data{idx_before}.Time, cp_solar_data{idx_before}.Generation_Wh_per_10min, time, 'nearest', 'extrap');
        if isnan(gen_before), gen_before = 0; end
    end
    
    if ~isempty(cp_solar_data{idx_after})
        gen_after = interp1(cp_solar_data{idx_after}.Time, cp_solar_data{idx_after}.Generation_Wh_per_10min, time, 'nearest', 'extrap');
        if isnan(gen_after), gen_after = 0; end
    end
    
    generation = max(0, weight_before * gen_before + weight_after * gen_after);
end

function speed_kmh = calculate_speed_from_energy_detailed(available_energy_wh, vehicle)
    energy_for_movement = available_energy_wh - vehicle.P_aux;
    
    if energy_for_movement <= 0
        speed_kmh = 0;
        return;
    end
    
    for test_speed = 40:2:120
        speed_ms = test_speed / 3.6;
        F_air = 0.5 * vehicle.rho * vehicle.Cd * vehicle.A * speed_ms^2;
        F_rolling = vehicle.fr * vehicle.mass * 9.81;
        P_mech = (F_air + F_rolling) * speed_ms;
        P_total = P_mech / vehicle.eta_total;
        
        if P_total >= energy_for_movement
            speed_kmh = test_speed;
            return;
        end
    end
    
    speed_kmh = 120;
end

function consumption = calculate_consumption_from_speed(speed_kmh, vehicle)
    if speed_kmh <= 0
        consumption = vehicle.P_aux;
        return;
    end
    
    speed_ms = speed_kmh / 3.6;
    F_air = 0.5 * vehicle.rho * vehicle.Cd * vehicle.A * speed_ms^2;
    F_rolling = vehicle.fr * vehicle.mass * 9.81;
    P_mech = (F_air + F_rolling) * speed_ms;
    P_motor = P_mech / vehicle.eta_total;
    
    consumption = P_motor + vehicle.P_aux;
end

function safe_speed = calculate_safe_speed(current_battery, generation, vehicle, minimum_battery)
    max_usable_energy = current_battery + generation - minimum_battery;
    
    if max_usable_energy <= vehicle.P_aux
        safe_speed = 0;
        return;
    end
    
    energy_for_movement = max_usable_energy - vehicle.P_aux;
    
    for test_speed = 20:5:100
        speed_ms = test_speed / 3.6;
        F_air = 0.5 * vehicle.rho * vehicle.Cd * vehicle.A * speed_ms^2;
        F_rolling = vehicle.fr * vehicle.mass * 9.81;
        P_mech = (F_air + F_rolling) * speed_ms;
        P_total = P_mech / vehicle.eta_total;
        
        if P_total >= energy_for_movement
            safe_speed = max(20, test_speed - 5);
            return;
        end
    end
    
    safe_speed = 100;
end

function display_daily_detailed_data(sim_results, optimal_days)
    fprintf('\n=== 各日の各時間ごとの詳細データ ===\n');
    
    race_days = ceil(optimal_days);
    
    for day = 1:race_days
        fprintf('\n--- Day %d ---\n', day);
        fprintf('時刻     | 速度[km/h] | 日射[W/m²] | 発電[Wh] | 消費[Wh] | 距離[km] | 残量[Wh] | 状態\n');
        fprintf('---------------------------------------------------------------------------------\n');
        
        % その日のデータを抽出
        day_start = dateshift(sim_results.Time(1), 'start', 'day') + days(day-1);
        day_end = day_start + days(1);
        
        day_mask = sim_results.Time >= day_start & sim_results.Time < day_end;
        day_data = sim_results(day_mask, :);
        
        for i = 1:height(day_data)
            row = day_data(i, :);
            fprintf('%s | %8.1f | %8.1f | %8.0f | %8.0f | %8.0f | %8.0f | %s\n', ...
                datestr(row.Time, 'HH:MM'), row.Speed_kmh, row.Radiation_W_m2, ...
                row.Generation_Wh, row.Consumption_Wh, row.Distance_km, row.Battery_Wh, row.Phase{1});
        end
    end
end

function create_race_focused_visualization(sim_results, optimal_days, battery_capacity, race_start, goal_reached)
    figure('Name', 'バッテリー残量推移（レース時間フォーカス）', 'Position', [100, 100, 1400, 600]);
    hold on; grid on;
    
    % レース時間のみ抽出
    race_data = extract_race_time_data(sim_results, race_start, optimal_days);
    
    if isempty(race_data)
        fprintf('レース時間データが見つかりません\n');
        return;
    end
    
    % 連続時間軸を作成（レース時間のみ）
    race_hours = (0:height(race_data)-1)';  % 0, 1, 2, ... のレース時間軸
    
    % バッテリー残量推移をプロット
    plot(race_hours, race_data.Battery_Wh, 'b-', 'LineWidth', 3, 'DisplayName', 'バッテリー残量');
    
    % 日別の境界線と背景色
    race_days = ceil(optimal_days);
    current_hour = 0;
    
    for day = 1:race_days
        % 初日は8:00-19:10 (約11時間)
        if day == 1
            day_hours = 11;
            patch([current_hour, current_hour + day_hours, current_hour + day_hours, current_hour], ...
                  [0, 0, battery_capacity*1.1, battery_capacity*1.1], [1 0.9 0.8], 'EdgeColor', 'none', 'FaceAlpha', 0.3, 'DisplayName', sprintf('Day %d', day));
        else
            % 2日目以降は朝充電-夕方充電 (約13時間)
            day_hours = 13;
            patch([current_hour, current_hour + day_hours, current_hour + day_hours, current_hour], ...
                  [0, 0, battery_capacity*1.1, battery_capacity*1.1], [0.8 0.9 1], 'EdgeColor', 'none', 'FaceAlpha', 0.3, 'HandleVisibility', 'off');
        end
        
        if day < race_days
            xline(current_hour + day_hours, 'k--', 'Alpha', 0.5, 'HandleVisibility', 'off');
        end
        
        current_hour = current_hour + day_hours;
    end
    
    if goal_reached
        xline(length(race_hours)-1, 'r-', 'LineWidth', 3, 'DisplayName', 'ゴール');
    end
    
    % 安全ライン
    yline(50, 'r--', '最低残量ライン', 'LineWidth', 2, 'Alpha', 0.7);
    
    title(sprintf('バッテリー残量推移（%.1f日計画・レース時間のみ）', optimal_days), 'FontSize', 16);
    xlabel('レース時間 [時間]', 'FontSize', 12);
    ylabel('バッテリー残量 [Wh]', 'FontSize', 12);
    ylim([0, battery_capacity * 1.05]);
    
    % X軸のラベルを調整
    xticks(0:6:length(race_hours));
    
    legend('Location', 'southwest', 'FontSize', 10);
    hold off;
end

function race_data = extract_race_time_data(sim_results, race_start, optimal_days)
    % レース時間のみのデータを抽出
    race_mask = false(height(sim_results), 1);
    
    race_days = ceil(optimal_days);
    
    for day = 1:race_days
        day_start = dateshift(race_start, 'start', 'day') + days(day-1);
        
        if day == 1
            % 初日: 8:00-19:10
            day_race_start = day_start + hours(8);
            day_race_end = day_start + hours(19) + minutes(10);
        else
            % 2日目以降: 朝充電開始-夕方充電終了
            day_race_start = day_start + hours(6) + minutes(20);
            day_race_end = day_start + hours(19) + minutes(10);
        end
        
        day_mask = sim_results.Time >= day_race_start & sim_results.Time <= day_race_end;
        race_mask = race_mask | day_mask;
    end
    
    race_data = sim_results(race_mask, :);
end