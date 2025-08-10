%% 0. 環境初期化
clear; clc; close all;
fprintf('=== ソーラーカー動的エネマネシステム（時間設定改善版） ===\n');

%% 1. 基本パラメータ設定
% 総走行時間を45時間で固定（8:00-17:00の9時間 × 5日）
total_driving_hours = 45; 
RACE_DURATION_DAYS = 5;

GOAL_DISTANCE_KM = 3022;
SIM_STEP_MINUTES = 10;

fprintf('\n=== レース計画設定 ===\n');
fprintf('総走行時間: %.2f時間 (%d日間)\n', total_driving_hours, RACE_DURATION_DAYS);
fprintf('新時間設定: 朝充電(6:20-7:50) | レース(8:00-17:00) | 夕充電(17:10-19:10)\n');
fprintf('戦略: 動的日割り予算戦略 (mghベース物理モデル)\n');
fprintf('目標: %.0fkm完走\n', GOAL_DISTANCE_KM);

BATTERY_CAPACITY_WH = 3055.0;
vehicle = struct();
vehicle.A = 0.8536; vehicle.Cd = 0.09; vehicle.mass = 210; vehicle.Crr = 0.003;
vehicle.rho = 1.1075; vehicle.eta_inverter = 0.98; 
vehicle.R_coil = 0.13; vehicle.K_t = 0.15; vehicle.K_iron = 0.0001;
vehicle.P_mech_loss = 5; vehicle.wheel_radius = 0.25;
g = 9.81;

%% 2. ルートと発電データの読み込み
fprintf('Step 1 & 2: パラメータとデータ読み込み中...\n');
route_table = readtable('route_km.csv');
route_table.Properties.VariableNames = {'distance_km', 'latitude', 'longitude', 'elevation_m'};
cp_distances = [0, 315, 583, 987, 1193, 1495, 1771, 2184, 2439, 2726, 3022];
cp_names = {'st', 'cp1', 'cp2', 'cp3', 'cp4', 'cp5', 'cp6', 'cp7', 'cp8', 'cp9', 'gl'};
cp_solar_data = cell(length(cp_names), 1);

% 全てのCSVファイルから最小・最大の日時を特定
min_datetime_all_files = datetime('9999-12-31 23:59:59');
max_datetime_all_files = datetime('0000-01-01 00:00:00');

for i = 1:length(cp_names)
    filename = sprintf('%s.csv', cp_names{i});
    solar_table = readtable(filename);
    solar_table.Properties.VariableNames = {'DateTime', 'Power_W'};
    if iscell(solar_table.DateTime), solar_table.DateTime = datetime(solar_table.DateTime, 'InputFormat', 'yyyy/MM/dd HH:mm'); end
    
    % 発電量計算にパネル面積と発電効率を乗算
    solar_table.Power_Wh_per_step = solar_table.Power_W * 6 * 0.254 * (SIM_STEP_MINUTES/60);
    
    cp_solar_data{i} = solar_table;

    % 最小・最大日時を更新
    if ~isempty(solar_table.DateTime)
        min_datetime_all_files = min(min_datetime_all_files, min(solar_table.DateTime));
        max_datetime_all_files = max(max_datetime_all_files, max(solar_table.DateTime));
    end
end

% レース開始日をCSVデータの最初の日付の8:00に設定
RACE_DATETIME_START = dateshift(min_datetime_all_files, 'start', 'day') + hours(8);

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

% 時間ごとの消費量予測用変数
hourly_consumption_prediction_wh = 0; 
hourly_distance_prediction_km = 0;
hourly_elevation_change_prediction_m = 0;
hour_start_time = NaT;
hour_start_distance_km = 0;
hour_start_elevation_m = 0;

% ★★★ 日ごとの統計変数を追加 ★★★
daily_start_distance_km = 0;
daily_total_generation_wh = 0;
daily_total_consumption_wh = 0;
daily_start_time = NaT;
race_total_generation_wh = 0;
race_total_consumption_wh = 0;

% シミュレーション開始時刻をCSVデータの最初の日付の6:20に合わせる
sim_timeline_start = dateshift(min_datetime_all_files, 'start', 'day') + hours(6) + minutes(20);
% シミュレーション終了時刻をレース期間の最終日の19:10に合わせる
sim_timeline_end = dateshift(RACE_DATETIME_START, 'start', 'day') + days(RACE_DURATION_DAYS-1) + hours(19) + minutes(10);

% シミュレーション期間が提供された太陽光データ期間を超える場合、警告を出す
if sim_timeline_end > max_datetime_all_files
    fprintf('警告: シミュレーション終了時刻 (%s) が提供された太陽光データ範囲 (%s) を超えています。\n', ...
            datestr(sim_timeline_end, 'yyyy/mm/dd HH:MM'), datestr(max_datetime_all_files, 'yyyy/mm/dd HH:MM'));
end

sim_timeline = sim_timeline_start:minutes(SIM_STEP_MINUTES):sim_timeline_end;

for i = 1:length(sim_timeline)
    current_time = sim_timeline(i);
    
    h = hour(current_time); m = minute(current_time);
    
    % ★★★ 修正された時間帯定義 ★★★
    is_race_time = (h >= 8 && h <= 17 && (h < 17 || m == 0)); % 08:00:00 - 17:00:59
    is_morning_charge = (h == 6 && m >= 20) || (h == 7 && m <= 50); % 06:20:00 - 07:50:59
    is_evening_charge = (h == 17 && m >= 10) || (h == 18) || (h == 19 && m <= 10); % 17:10:00 - 19:10:59
    
    % ★★★ デバッグ出力削除：時間帯判定 ★★★
    % if ~is_race_time && ~is_morning_charge && ~is_evening_charge
    %     fprintf('デバッグ：不明な時間帯 %s (h=%d, m=%d) | レース:%d 朝:%d 夕:%d\n', ...
    %             datestr(current_time, 'mm/dd HH:MM'), h, m, is_race_time, is_morning_charge, is_evening_charge);
    % end
    
    if cp_stop_timer_minutes > 0
        cp_stop_timer_minutes = cp_stop_timer_minutes - SIM_STEP_MINUTES;
        if cp_stop_timer_minutes <= 0, is_leaving_cp = true; end
    end
    
    % レース開始時刻（8:00）またはCP出発時に日割り予算をリセット
    if (h == 8 && m == 0) || is_leaving_cp
        day_of_race = floor(days(current_time - RACE_DATETIME_START)) + 1;
        remaining_days = RACE_DURATION_DAYS - day_of_race + 1;
        if remaining_days <= 0, remaining_days = 1; end % 最終日以降は1日として計算
        
        daily_battery_consumption_target_wh = current_battery_wh / remaining_days;
        cumulative_battery_consumption_wh = 0;
        
        % ★★★ 日ごとの統計をリセット ★★★
        if h == 8 && m == 0
            daily_start_distance_km = current_distance_km;
            daily_total_generation_wh = 0;
            daily_total_consumption_wh = 0;
            daily_start_time = current_time;
        end
        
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
    else
        % ★★★ デバッグ出力削除：発電しない時間帯 ★★★
        % fprintf('デバッグ：発電なし時間帯 %s | 状態判定: レース=%d 朝=%d 夕=%d\n', ...
        %         datestr(current_time, 'mm/dd HH:MM'), is_race_time, is_morning_charge, is_evening_charge);
    end

    step_consumption_wh = 0;
    actual_speed_kmh = 0;
    strategy_state = "充電/待機";
    
    if is_race_time
        if cp_stop_timer_minutes > 0
            strategy_state = "CP停止中";
            current_battery_wh = min(BATTERY_CAPACITY_WH, current_battery_wh + step_generation_wh);
            step_consumption_wh = 0;
        else
            strategy_state = "日割予算走行";
            day_end_time = dateshift(current_time, 'start', 'day') + hours(17);
            remaining_race_minutes_today = max(0, (datenum(day_end_time) - datenum(current_time)) * 24 * 60);
            remaining_battery_budget_wh = daily_battery_consumption_target_wh - cumulative_battery_consumption_wh;
            
            step_battery_budget_wh = 0;
            if remaining_race_minutes_today > 0
                step_battery_budget_wh = (remaining_battery_budget_wh / remaining_race_minutes_today) * SIM_STEP_MINUTES;
            end
            
            available_energy_wh = max(0, step_battery_budget_wh + step_generation_wh); 
            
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

            for cp_idx = 2:10 % cp_distances(2) is CP1, cp_distances(10) is CP9
                if ~cp_passed_flags(cp_idx) && prev_distance_km < cp_distances(cp_idx) && current_distance_km >= cp_distances(cp_idx)
                    cp_passed_flags(cp_idx) = true;
                    cp_stop_timer_minutes = 30;
                    fprintf('  >> %s: %s (%.1f km) 到達！ 30分間停止します <<\n', datestr(current_time, 'mm/dd HH:MM'), upper(cp_names{cp_idx}), cp_distances(cp_idx));
                    break;
                end
            end
        end
    else % レース時間外 (充電/待機時間)
        current_battery_wh = min(BATTERY_CAPACITY_WH, current_battery_wh + step_generation_wh);
        step_consumption_wh = 0;
    end
    
    new_row = {current_time, current_battery_wh, current_distance_km, actual_speed_kmh, step_generation_wh, step_consumption_wh, strategy_state};
    sim_results = [sim_results; new_row];
    
    % ★★★ 日ごとの統計を累積 ★★★
    daily_total_generation_wh = daily_total_generation_wh + step_generation_wh;
    daily_total_consumption_wh = daily_total_consumption_wh + step_consumption_wh;
    race_total_generation_wh = race_total_generation_wh + step_generation_wh;
    race_total_consumption_wh = race_total_consumption_wh + step_consumption_wh;
    
    % ★★★ デバッグ出力削除 ★★★
    % if ~is_race_time && step_consumption_wh > 0
    %     fprintf('警告：充電時間中に消費発生！ %s | 状態: %s | 消費: %.1f Wh | 発電: %.1f Wh | バッテリー: %.1f Wh\n', ...
    %             datestr(current_time, 'mm/dd HH:MM'), strategy_state, step_consumption_wh, step_generation_wh, current_battery_wh);
    % end
    % 
    % if i > 1 && (current_battery_wh < sim_results{end-1, 2} - 50) && ~is_race_time
    %     fprintf('警告：充電時間中にバッテリー大幅減少！ %s | 前回: %.1f → 今回: %.1f (差: %.1f Wh)\n', ...
    %             datestr(current_time, 'mm/dd HH:MM'), sim_results{end-1, 2}, current_battery_wh, current_battery_wh - sim_results{end-1, 2});
    % end
    
    % ★★★ 修正された時間ごとのサマリー表示（1時間予測値） ★★★
    if minute(current_time) == 0 && second(current_time) == 0
        % レース時間中の整時のみ予測サマリーを表示
        if is_race_time
            hour_start_time = current_time;
            hour_start_distance_km = current_distance_km;
            hour_start_elevation_m = interp1(route_table.distance_km, route_table.elevation_m, current_distance_km, 'linear', 'extrap');
            
            % 次の60分間（17:00で終了するため）の予測を計算
            prediction_end_time = current_time + minutes(60);
            if hour(prediction_end_time) > 17 || (hour(prediction_end_time) == 17 && minute(prediction_end_time) > 0)
                prediction_end_time = dateshift(current_time, 'start', 'day') + hours(17);
            end
            
            [predicted_hourly_consumption_wh, predicted_distance_km_val, predicted_elevation_m_val, predicted_gradient_percent_val, predicted_gradient_angle_deg_val] = ...
                getPredictedHourlySummary(current_time, prediction_end_time, current_battery_wh, current_distance_km, daily_battery_consumption_target_wh, cumulative_battery_consumption_wh, vehicle, g, SIM_STEP_MINUTES, cp_solar_data, cp_distances, route_table);
            
            % 平均速度を計算（60分間の予測）
            prediction_duration_hours = minutes(prediction_end_time - current_time) / 60;
            predicted_average_speed_kmh = predicted_distance_km_val / prediction_duration_hours;
            
            fprintf('--- %s - %s 消費予測サマリー --- \n', datestr(current_time, 'mm/dd HH:MM'), datestr(prediction_end_time, 'mm/dd HH:MM'));
            fprintf('  予測消費: %5.1f Wh | 予測走行距離: %5.1f km | 予測標高変化: %5.1f m | 予測勾配: %5.2f %% (角度: %5.2f deg) | 平均速度: %5.1f km/h\n', ...
                    predicted_hourly_consumption_wh, predicted_distance_km_val, predicted_elevation_m_val, predicted_gradient_percent_val, predicted_gradient_angle_deg_val, predicted_average_speed_kmh);
        end
    end

    % 既存の毎時00分での詳細表示（現在のステップの状況）
    if mod(minute(current_time), 60) == 0 && is_race_time 
        fprintf('%s | %-12s | 発電: %5.1f | 消費: %5.1f | 速度: %5.1f | 距離: %6.1f | 残量: %.1f\n', ...
                datestr(current_time, 'mm/dd HH:MM'), strategy_state, step_generation_wh, step_consumption_wh, actual_speed_kmh, current_distance_km, current_battery_wh);
    end
    
    % ★★★ 修正された日終了時刻（17:00） ★★★
    if (h == 17 && m == 0)
        % ★★★ 日ごとの統計計算と表示 ★★★
        daily_distance_km = current_distance_km - daily_start_distance_km;
        daily_duration_hours = hours(current_time - daily_start_time);
        daily_average_speed_kmh = 0;
        if daily_duration_hours > 0
            daily_average_speed_kmh = daily_distance_km / daily_duration_hours;
        end
        
        fprintf('--- Day End Summary ---\n');
        fprintf('目標バッテリー消費: %.1f Wh, 実績バッテリー消費: %.1f Wh\n', daily_battery_consumption_target_wh, cumulative_battery_consumption_wh);
        fprintf('一日の走行距離: %.1f km | 平均速度: %.1f km/h | 合計日射量: %.1f Wh\n', ...
                daily_distance_km, daily_average_speed_kmh, daily_total_generation_wh);
        fprintf('一日の消費量: %.1f Wh | 一日の発電量: %.1f Wh\n', ...
                daily_total_consumption_wh, daily_total_generation_wh);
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

% ★★★ レース全体の統計表示 ★★★
fprintf('\n=== レース統計サマリー ===\n');
fprintf('レース中総合消費量: %.1f Wh\n', race_total_consumption_wh);
fprintf('レース中総合充電量: %.1f Wh\n', race_total_generation_wh);
fprintf('エネルギー収支: %.1f Wh (充電量 - 消費量)\n', race_total_generation_wh - race_total_consumption_wh);
if goal_reached
    total_race_distance = GOAL_DISTANCE_KM;
    total_race_duration = hours(goal_time - RACE_DATETIME_START);
else
    total_race_distance = current_distance_km;
    total_race_duration = hours(current_time - RACE_DATETIME_START);
end
fprintf('総走行距離: %.1f km\n', total_race_distance);
if total_race_duration > 0
    fprintf('レース全体平均速度: %.1f km/h\n', total_race_distance / total_race_duration);
end
fprintf('エネルギー効率: %.2f Wh/km (消費量/距離)\n', race_total_consumption_wh / total_race_distance);

%% 5. 結果可視化
fprintf('\nStep 5: 結果グラフを作成中...\n');

% ★★★ 修正されたグラフ表示範囲 ★★★
ACTIVE_START_HOUR = 6;
ACTIVE_START_MINUTE = 20;
ACTIVE_END_HOUR = 19;
ACTIVE_END_MINUTE = 10;

% 修正されたアクティブ期間の継続時間計算
ACTIVE_PERIOD_DURATION_MINUTES = (ACTIVE_END_HOUR * 60 + ACTIVE_END_MINUTE) - (ACTIVE_START_HOUR * 60 + ACTIVE_START_MINUTE);

% グラフ作成用の変数初期化
transformed_plot_times = [];
transformed_plot_batteries = [];
cp_plot_times = [];
cp_plot_batteries = [];
cp_plot_labels = {};

% 一日目のアクティブ期間開始時刻
first_active_period_abs_start = dateshift(RACE_DATETIME_START, 'start', 'day') + hours(ACTIVE_START_HOUR) + minutes(ACTIVE_START_MINUTE);

% 各データポイントを変換してプロット用データを作成
for k = 1:length(sim_results.Time)
    current_sim_time = sim_results.Time(k);
    current_day_midnight = dateshift(current_sim_time, 'start', 'day');
    
    % 現在の日のアクティブウィンドウを定義
    active_window_start_abs = current_day_midnight + hours(ACTIVE_START_HOUR) + minutes(ACTIVE_START_MINUTE);
    active_window_end_abs = current_day_midnight + hours(ACTIVE_END_HOUR) + minutes(ACTIVE_END_MINUTE);
    
    % レース開始日のミッドナイトからの日数オフセットを計算
    day_offset_from_race_start = floor(days(current_day_midnight - dateshift(RACE_DATETIME_START, 'start', 'day')));
    
    % 現在の日のアクティブ期間内での時間を計算
    time_within_day_active = minutes(current_sim_time - active_window_start_abs);
    
    % 変換された時間を計算
    current_transformed_time = day_offset_from_race_start * ACTIVE_PERIOD_DURATION_MINUTES + time_within_day_active;

    % アクティブウィンドウ内の点をメインラインのプロットに追加
    if current_sim_time >= active_window_start_abs && current_sim_time <= active_window_end_abs
        transformed_plot_times = [transformed_plot_times; current_transformed_time];
        transformed_plot_batteries = [transformed_plot_batteries; sim_results.Battery_Wh(k)];
    end

    % CP到達イベントをチェック
    if contains(sim_results.Event{k}, 'CP') && contains(sim_results.Event{k}, '到達')
        if current_sim_time >= active_window_start_abs && current_sim_time <= active_window_end_abs
            cp_plot_times = [cp_plot_times; current_transformed_time];
            cp_plot_batteries = [cp_plot_batteries; sim_results.Battery_Wh(k)];
            cp_name_match = regexp(sim_results.Event{k}, '(CP\d+)', 'tokens', 'once');
            if ~isempty(cp_name_match)
                cp_plot_labels = [cp_plot_labels; cp_name_match{1}];
            else
                cp_plot_labels = [cp_plot_labels; 'CP'];
            end
        end
    end
end

% 夜間の破線接続を追加（削除）
% overnight_connection_x = [];
% overnight_connection_y = [];
% 
% for day_idx = 0:RACE_DURATION_DAYS-2
%     % 現在の日の夕方充電終了時刻
%     end_of_day_abs_time = dateshift(RACE_DATETIME_START, 'start', 'day') + days(day_idx) + hours(ACTIVE_END_HOUR) + minutes(ACTIVE_END_MINUTE);
%     % 次の日の朝充電開始時刻
%     start_of_next_day_abs_time = dateshift(RACE_DATETIME_START, 'start', 'day') + days(day_idx+1) + hours(ACTIVE_START_HOUR) + minutes(ACTIVE_START_MINUTE);
% 
%     [~, idx_end_current_day] = min(abs(sim_results.Time - end_of_day_abs_time));
%     [~, idx_start_next_day] = min(abs(sim_results.Time - start_of_next_day_abs_time));
%     
%     batt_end_current_day = sim_results.Battery_Wh(idx_end_current_day);
%     batt_start_next_day = sim_results.Battery_Wh(idx_start_next_day);
% 
%     transformed_end_current_day = day_idx * ACTIVE_PERIOD_DURATION_MINUTES + minutes(end_of_day_abs_time - (dateshift(end_of_day_abs_time, 'start', 'day') + hours(ACTIVE_START_HOUR) + minutes(ACTIVE_START_MINUTE)));
%     transformed_start_next_day = (day_idx + 1) * ACTIVE_PERIOD_DURATION_MINUTES + minutes(start_of_next_day_abs_time - (dateshift(start_of_next_day_abs_time, 'start', 'day') + hours(ACTIVE_START_HOUR) + minutes(ACTIVE_START_MINUTE)));
%     
%     overnight_connection_x = [overnight_connection_x; transformed_end_current_day; transformed_start_next_day];
%     overnight_connection_y = [overnight_connection_y; batt_end_current_day; batt_start_next_day];
% end

% グラフプロット
figure('Name', 'ソーラーカーレース シミュレーション結果 (時間設定改善版)', 'Position', [100, 100, 1600, 700]);
hold on; grid on;

% 背景色パッチを描画
cumulative_patch_duration = 0;
for day_idx = 0:RACE_DURATION_DAYS-1
    transformed_morning_charge_start = cumulative_patch_duration;
    
    % ★★★ 修正された時間境界 ★★★
    transformed_morning_charge_end = transformed_morning_charge_start + minutes(hours(7) + minutes(50) - (hours(ACTIVE_START_HOUR) + minutes(ACTIVE_START_MINUTE)));
    transformed_race_start = transformed_morning_charge_start + minutes(hours(8) - (hours(ACTIVE_START_HOUR) + minutes(ACTIVE_START_MINUTE)));
    transformed_race_end = transformed_morning_charge_start + minutes(hours(17) - (hours(ACTIVE_START_HOUR) + minutes(ACTIVE_START_MINUTE)));
    transformed_evening_charge_start = transformed_morning_charge_start + minutes(hours(17) + minutes(10) - (hours(ACTIVE_START_HOUR) + minutes(ACTIVE_START_MINUTE)));
    transformed_evening_charge_end = transformed_morning_charge_start + minutes(hours(ACTIVE_END_HOUR) + minutes(ACTIVE_END_MINUTE) - (hours(ACTIVE_START_HOUR) + minutes(ACTIVE_START_MINUTE)));

    % 朝充電パッチ
    patch([transformed_morning_charge_start, transformed_morning_charge_end, transformed_morning_charge_end, transformed_morning_charge_start], ...
          [0, 0, BATTERY_CAPACITY_WH*1.1, BATTERY_CAPACITY_WH*1.1], ...
          [0.8 0.95 1], 'EdgeColor', 'none', 'FaceAlpha', 0.7, 'DisplayName', '朝充電(6:20-7:50)');
    
    % レース時間パッチ
    patch([transformed_race_start, transformed_race_end, transformed_race_end, transformed_race_start], ...
          [0, 0, BATTERY_CAPACITY_WH*1.1, BATTERY_CAPACITY_WH*1.1], [1 1 0.8], 'EdgeColor', 'none', 'FaceAlpha', 0.7, 'DisplayName', 'レース(8:00-17:00)');
    
    % 夕充電パッチ
    patch([transformed_evening_charge_start, transformed_evening_charge_end, transformed_evening_charge_end, transformed_evening_charge_start], ...
          [0, 0, BATTERY_CAPACITY_WH*1.1, BATTERY_CAPACITY_WH*1.1], ...
          [0.8 0.95 1], 'EdgeColor', 'none', 'FaceAlpha', 0.7, 'HandleVisibility', 'off');
    
    cumulative_patch_duration = cumulative_patch_duration + ACTIVE_PERIOD_DURATION_MINUTES;
end

% レース時間のみ移動平均を適用
window_size = 10;
smoothed_batteries_for_plot = transformed_plot_batteries;

cumulative_duration_for_smoothing_idx = 0; 
for day_idx = 0:RACE_DURATION_DAYS-1
    transformed_day_start_active = cumulative_duration_for_smoothing_idx;
    transformed_race_start_time = transformed_day_start_active + minutes(hours(8) - (hours(ACTIVE_START_HOUR) + minutes(ACTIVE_START_MINUTE)));
    transformed_race_end_time = transformed_day_start_active + minutes(hours(17) - (hours(ACTIVE_START_HOUR) + minutes(ACTIVE_START_MINUTE)));

    idx_race_time_segment = find(transformed_plot_times >= transformed_race_start_time & transformed_plot_times <= transformed_race_end_time);
    
    if ~isempty(idx_race_time_segment)
        race_time_batteries_segment = transformed_plot_batteries(idx_race_time_segment);
        
        if length(race_time_batteries_segment) >= window_size
            smoothed_segment = movmean(race_time_batteries_segment, window_size);
        else
            smoothed_segment = race_time_batteries_segment;
        end
        
        smoothed_batteries_for_plot(idx_race_time_segment) = smoothed_segment;
    end
    
    cumulative_duration_for_smoothing_idx = cumulative_duration_for_smoothing_idx + ACTIVE_PERIOD_DURATION_MINUTES;
end

% バッテリー残量ラインをプロット
plot(transformed_plot_times, smoothed_batteries_for_plot, 'b-', 'LineWidth', 2.5, 'DisplayName', 'バッテリー残量');

% 夜間破線をプロット（削除）
% if ~isempty(overnight_connection_x)
%     overnight_connection_x_reshaped = reshape(overnight_connection_x, 2, [])';
%     overnight_connection_y_reshaped = reshape(overnight_connection_y, 2, [])';
%     
%     for seg_idx = 1:size(overnight_connection_x_reshaped, 1)
%         plot(overnight_connection_x_reshaped(seg_idx,:), overnight_connection_y_reshaped(seg_idx,:), 'k--', 'LineWidth', 1, 'HandleVisibility', 'off');
%     end
% end

% 縦線を追加（すべての線を削除）
% cumulative_line_duration = 0;
% for day_idx = 0:RACE_DURATION_DAYS-1
%     transformed_morning_charge_start_line = cumulative_line_duration;
%     transformed_morning_charge_end_line = cumulative_line_duration + minutes(hours(7) + minutes(50) - (hours(ACTIVE_START_HOUR) + minutes(ACTIVE_START_MINUTE)));
%     transformed_race_start_line = cumulative_line_duration + minutes(hours(8) - (hours(ACTIVE_START_HOUR) + minutes(ACTIVE_START_MINUTE)));
%     transformed_race_end_line = cumulative_line_duration + minutes(hours(17) - (hours(ACTIVE_START_HOUR) + minutes(ACTIVE_START_MINUTE)));
%     transformed_evening_charge_start_line = cumulative_line_duration + minutes(hours(17) + minutes(10) - (hours(ACTIVE_START_HOUR) + minutes(ACTIVE_START_MINUTE)));
%     transformed_evening_charge_end_line = cumulative_line_duration + minutes(hours(ACTIVE_END_HOUR) + minutes(ACTIVE_END_MINUTE) - (hours(ACTIVE_START_HOUR) + minutes(ACTIVE_START_MINUTE)));
%     
%     % 点線（':'）をコメントアウトし、破線（'--'）のみ表示
%     % xline(transformed_morning_charge_start_line, 'k:', 'HandleVisibility','off'); % 6:20
%     % xline(transformed_morning_charge_end_line, 'k:', 'HandleVisibility','off'); % 7:50
%     xline(transformed_race_start_line, 'k--', 'HandleVisibility','off'); % 8:00
%     xline(transformed_race_end_line, 'k--', 'HandleVisibility','off'); % 17:00
%     % xline(transformed_evening_charge_start_line, 'k:', 'HandleVisibility','off'); % 17:10
%     % xline(transformed_evening_charge_end_line, 'k:', 'HandleVisibility','off'); % 19:10
%     
%     cumulative_line_duration = cumulative_line_duration + ACTIVE_PERIOD_DURATION_MINUTES;
% end

% CPマーカーをプロット
if ~isempty(cp_plot_times)
    plot(cp_plot_times, cp_plot_batteries, 'ro', 'MarkerSize', 8, 'LineWidth', 1.5, 'DisplayName', 'CP到達');
    for cp_i = 1:length(cp_plot_times)
        text(cp_plot_times(cp_i), cp_plot_batteries(cp_i) + BATTERY_CAPACITY_WH*0.03, cp_plot_labels{cp_i}, ...
             'HorizontalAlignment', 'center', 'VerticalAlignment', 'bottom', 'FontSize', 8, 'Color', 'r');
    end
end

% ゴールラインを追加
if goal_reached
    goal_day_num = floor(days(goal_time - dateshift(RACE_DATETIME_START, 'start', 'day')));
    goal_time_relative_to_day_active_start = minutes(goal_time - (dateshift(RACE_DATETIME_START, 'start', 'day') + days(goal_day_num) + hours(ACTIVE_START_HOUR) + minutes(ACTIVE_START_MINUTE)));
    transformed_goal_time = goal_day_num * ACTIVE_PERIOD_DURATION_MINUTES + goal_time_relative_to_day_active_start;
    
    xline(transformed_goal_time, 'r-', 'LineWidth', 2.5, 'DisplayName', sprintf('Goal: %s', datestr(goal_time, 'HH:MM')));
end

title(sprintf('バッテリー残量推移（%d日間・時間設定改善版）', RACE_DURATION_DAYS), 'FontSize', 16);
xlabel('日時', 'FontSize', 12);
ylabel('バッテリー残量 [Wh]', 'FontSize', 12);
ylim([0, BATTERY_CAPACITY_WH * 1.05]);

% X軸のティックとラベル設定
x_ticks_plot = [];
x_labels_plot = {};
cumulative_tick_duration = 0;

x_ticks_plot = [x_ticks_plot, 0];
x_labels_plot = [x_labels_plot, datestr(first_active_period_abs_start, 'HH:MM')]; 

for day_idx = 0:RACE_DURATION_DAYS-1
    current_day_midnight = dateshift(RACE_DATETIME_START, 'start', 'day') + days(day_idx); 
    
    % 朝充電終了 (7:50)
    t_mc_end_transformed = cumulative_tick_duration + minutes(hours(7) + minutes(50) - (hours(ACTIVE_START_HOUR) + minutes(ACTIVE_START_MINUTE)));
    x_ticks_plot = [x_ticks_plot, t_mc_end_transformed];
    x_labels_plot = [x_labels_plot, '7:50'];
    
    % レース開始 (8:00)
    t_race_start_transformed = cumulative_tick_duration + minutes(hours(8) - (hours(ACTIVE_START_HOUR) + minutes(ACTIVE_START_MINUTE)));
    x_ticks_plot = [x_ticks_plot, t_race_start_transformed];
    x_labels_plot = [x_labels_plot, '8:00'];
    
    % レース終了 (16:50)
    t_race_end_transformed = cumulative_tick_duration + minutes(hours(16) + minutes(50) - (hours(ACTIVE_START_HOUR) + minutes(ACTIVE_START_MINUTE)));
    x_ticks_plot = [x_ticks_plot, t_race_end_transformed];
    x_labels_plot = [x_labels_plot, '16:50'];

    % 夕充電開始 (17:00)
    t_ec_start_transformed = cumulative_tick_duration + minutes(hours(17) - (hours(ACTIVE_START_HOUR) + minutes(ACTIVE_START_MINUTE)));
    x_ticks_plot = [x_ticks_plot, t_ec_start_transformed];
    x_labels_plot = [x_labels_plot, '17:00'];

    % 夕充電終了 (19:10)
    t_ec_end_transformed = cumulative_tick_duration + minutes(hours(ACTIVE_END_HOUR) + minutes(ACTIVE_END_MINUTE) - (hours(ACTIVE_START_HOUR) + minutes(ACTIVE_START_MINUTE)));
    x_ticks_plot = [x_ticks_plot, t_ec_end_transformed];
    x_labels_plot = [x_labels_plot, '19:10'];

    % 次の日の朝充電開始 (最終日でない場合)
    if day_idx < RACE_DURATION_DAYS - 1
        t_next_day_active_start_transformed = cumulative_tick_duration + ACTIVE_PERIOD_DURATION_MINUTES;
        x_ticks_plot = [x_ticks_plot, t_next_day_active_start_transformed];
        x_labels_plot = [x_labels_plot, '6:20']; 
    end
    
    cumulative_tick_duration = cumulative_tick_duration + ACTIVE_PERIOD_DURATION_MINUTES;
end

[x_ticks_plot, unique_idx] = unique(x_ticks_plot);
x_labels_plot = x_labels_plot(unique_idx);

xticks(x_ticks_plot);
xticklabels(x_labels_plot);
xtickangle(30);

if ~isempty(transformed_plot_times)
    xlim([min(transformed_plot_times), max(transformed_plot_times)]);
end

legend('Location', 'southwest', 'FontSize', 10);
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
    
    if isnan(gen_before), gen_before = 0; end
    if isnan(gen_after), gen_after = 0; end 

    generation_wh = max(0, weight_before * gen_before + weight_after * gen_after);
end

function [speed_kmh, consumption_wh] = calculateOptimalSpeed(available_energy_wh, current_distance_km, route_table, vehicle, g, step_minutes)
    MIN_DESIRED_SPEED_KMH = 80;
    MIN_DESIRED_SPEED_MS = MIN_DESIRED_SPEED_KMH / 3.6;
    MAX_PHYSICAL_SPEED_MS = 100 / 3.6;

    consumption_func = @(v_ms) calculateConsumptionAtSpeed(v_ms * 3.6, current_distance_km, route_table, vehicle, g, step_minutes);
    target_func = @(v_ms) consumption_func(v_ms) - available_energy_wh;

    v_ms_optimal = 0;
    
    if available_energy_wh > 0
        if target_func(MAX_PHYSICAL_SPEED_MS) < 0 
            v_ms_optimal = MAX_PHYSICAL_SPEED_MS;
        else
            try
                v_ms_optimal = fzero(target_func, [0, MAX_PHYSICAL_SPEED_MS], optimset('Display', 'off'));
            catch
                v_ms_optimal = 0;
            end
        end
    end
    
    v_ms_optimal = max(0, min(v_ms_optimal, MAX_PHYSICAL_SPEED_MS));

    speed_kmh = v_ms_optimal * 3.6;
    consumption_wh = consumption_func(v_ms_optimal);
end

function consumption_wh = calculateConsumptionAtSpeed(speed_kmh, current_distance_km, route_table, vehicle, g, step_minutes)
    v_ms = speed_kmh / 3.6;
    
    P_ctrl_w = 10;
    P_ctrl_wh = P_ctrl_w * (step_minutes / 60);

    if speed_kmh <= 0
        consumption_wh = 0;
        return;
    end
    
    F_air = 0.5 * vehicle.rho * vehicle.Cd * vehicle.A * v_ms^2;
    F_roll = vehicle.Crr * vehicle.mass * g;
    
    distance_moved_m = v_ms * (step_minutes * 60);
    
    min_route_dist = min(route_table.distance_km);
    max_route_dist = max(route_table.distance_km);

    current_distance_for_interp = max(min_route_dist, min(max_route_dist, current_distance_km));
    start_elev = interp1(route_table.distance_km, route_table.elevation_m, current_distance_for_interp, 'linear', 'extrap');
    
    end_distance_for_interp = max(min_route_dist, min(max_route_dist, current_distance_km + (distance_moved_m/1000)));
    end_elev = interp1(route_table.distance_km, route_table.elevation_m, end_distance_for_interp, 'linear', 'extrap');
    
    elevation_change_m = end_elev - start_elev;
    
    F_slope = 0;
    if distance_moved_m > 0
        sin_theta = elevation_change_m / distance_moved_m;
        F_slope = vehicle.mass * g * sin_theta;
        
        if F_slope < 0
            F_slope = 0;
        end
    end

    P_mech_out = (F_air + F_roll + F_slope) * v_ms;
    
    P_motor_in_watts = 0;
    
    P_mech_loss_motor = vehicle.P_mech_loss; 
    
    motor_rpm = (v_ms / (2 * pi * vehicle.wheel_radius)) * 60;
    P_iron_loss = vehicle.K_iron * motor_rpm^2;
    
    required_torque = P_mech_out / (v_ms / vehicle.wheel_radius);
    motor_current = required_torque / vehicle.K_t;
    P_copper_loss = motor_current^2 * vehicle.R_coil;
    
    P_motor_in_watts = P_mech_out + P_copper_loss + P_iron_loss + P_mech_loss_motor;
    
    P_motor_in_watts = max(0, P_motor_in_watts);
    
    P_inverter_in_watts = P_motor_in_watts / vehicle.eta_inverter;

    consumption_wh = P_inverter_in_watts * (step_minutes / 60) + P_ctrl_wh;
end

% ★★★ 修正された予測サマリー関数 ★★★
function [predicted_hourly_consumption_wh, predicted_distance_km, predicted_elevation_m, predicted_gradient_percent, predicted_gradient_angle_deg] = getPredictedHourlySummary(start_time, end_time, current_battery_wh_at_start, current_distance_km_at_start, daily_battery_consumption_target_wh, cumulative_battery_consumption_wh_at_start, vehicle, g, SIM_STEP_MINUTES, cp_solar_data, cp_distances, route_table)
    
    temp_current_battery_wh = current_battery_wh_at_start;
    temp_current_distance_km = current_distance_km_at_start;
    temp_cumulative_battery_consumption_wh = cumulative_battery_consumption_wh_at_start;
    
    predicted_hourly_consumption_wh = 0;
    predicted_distance_moved_km = 0;
    
    start_elev_for_prediction = interp1(route_table.distance_km, route_table.elevation_m, temp_current_distance_km, 'linear', 'extrap');
    
    % 予測期間の分数を計算
    prediction_duration_minutes = minutes(end_time - start_time);
    num_steps_in_prediction = prediction_duration_minutes / SIM_STEP_MINUTES;
    
    for step_idx_in_prediction = 0:(num_steps_in_prediction-1)
        future_time_for_step = start_time + minutes(step_idx_in_prediction * SIM_STEP_MINUTES);
        
        % レース終了時刻を17:00に修正
        day_end_time_for_pred_step = dateshift(future_time_for_step, 'start', 'day') + hours(17);
        remaining_race_minutes_today_for_pred_step = max(0, (datenum(day_end_time_for_pred_step) - datenum(future_time_for_step)) * 24 * 60);
        
        remaining_battery_budget_wh_for_pred_step = daily_battery_consumption_target_wh - temp_cumulative_battery_consumption_wh;
        step_battery_budget_wh_for_pred_step = 0;
        if remaining_race_minutes_today_for_pred_step > 0
            step_battery_budget_wh_for_pred_step = (remaining_battery_budget_wh_for_pred_step / remaining_race_minutes_today_for_pred_step) * SIM_STEP_MINUTES;
        end
        
        step_generation_wh_for_pred_step = calculateGenerationAtLocation(cp_solar_data, cp_distances, temp_current_distance_km, future_time_for_step, SIM_STEP_MINUTES);
        
        available_energy_wh_for_pred_step = max(0, step_battery_budget_wh_for_pred_step + step_generation_wh_for_pred_step);
        
        [pred_speed_kmh, pred_step_consumption_wh] = calculateOptimalSpeed(available_energy_wh_for_pred_step, temp_current_distance_km, route_table, vehicle, g, SIM_STEP_MINUTES);
        
        predicted_hourly_consumption_wh = predicted_hourly_consumption_wh + pred_step_consumption_wh;
        
        distance_moved_this_step = pred_speed_kmh * (SIM_STEP_MINUTES / 60);
        predicted_distance_moved_km = predicted_distance_moved_km + distance_moved_this_step;
        
        temp_current_distance_km = temp_current_distance_km + distance_moved_this_step;
        battery_draw_wh_this_step = pred_step_consumption_wh - step_generation_wh_for_pred_step;
        temp_cumulative_battery_consumption_wh = temp_cumulative_battery_consumption_wh + battery_draw_wh_this_step;
    end
    
    end_elev_for_prediction = interp1(route_table.distance_km, route_table.elevation_m, temp_current_distance_km, 'linear', 'extrap');
    predicted_elevation_m = end_elev_for_prediction - start_elev_for_prediction;
    
    predicted_gradient_percent = 0;
    predicted_gradient_angle_deg = 0;
    if predicted_distance_moved_km > 0
        predicted_gradient_percent = (predicted_elevation_m / (predicted_distance_moved_km * 1000)) * 100;
        predicted_gradient_angle_rad = atan2(predicted_elevation_m, predicted_distance_moved_km * 1000);
        predicted_gradient_angle_deg = rad2deg(predicted_gradient_angle_rad);
    end

    predicted_distance_km = predicted_distance_moved_km;
end