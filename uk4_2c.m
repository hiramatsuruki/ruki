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
definput = {'54'}; % デフォルト値を54時間に変更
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
% RACE_DATETIME_START はCSVデータから動的に設定するため、ここでは仮の値
SIM_STEP_MINUTES = 10;

fprintf('\n=== レース計画設定 ===\n');
fprintf('総走行時間: %d時間 (%d日間)\n', total_driving_hours, RACE_DURATION_DAYS);
fprintf('戦略: 動的日割り予算戦略 (mghベース物理モデル)\n');
fprintf('目標: %.0fkm完走\n', GOAL_DISTANCE_KM);

BATTERY_CAPACITY_WH = 3055.0;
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
    is_race_time = (h >= 8 && h < 17);
    is_morning_charge = (h == 6 && m >= 20) || (h == 7);
    is_evening_charge = (h >= 17 && h < 19) || (h == 19 && m < 10);
    
    if cp_stop_timer_minutes > 0
        cp_stop_timer_minutes = cp_stop_timer_minutes - SIM_STEP_MINUTES;
        if cp_stop_timer_minutes <= 0, is_leaving_cp = true; end
    end
    
    % レース開始時刻（8:00）またはCP出発時に日割り予算をリセット
    if (h == 8 && m == 0 && minute(current_time) == 0 && second(current_time) == 0) || is_leaving_cp
        day_of_race = floor(days(current_time - RACE_DATETIME_START)) + 1;
        remaining_days = RACE_DURATION_DAYS - day_of_race + 1;
        if remaining_days <= 0, remaining_days = 1; end % 最終日以降は1日として計算
        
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
            
            % available_energy_wh の計算はここで一度だけ行い、負にならないようにする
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
    
    if mod(minute(current_time), 30) == 0 && (is_race_time || (h==8 && m==0)) % 変更点: 60を30に変更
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

% Define the active period start and end offsets from midnight for each day
ACTIVE_START_HOUR = 6;
ACTIVE_START_MINUTE = 20;
ACTIVE_END_HOUR = 19;
ACTIVE_END_MINUTE = 10;

% Calculate the duration of the active period in minutes
ACTIVE_PERIOD_DURATION_MINUTES = (ACTIVE_END_HOUR * 60 + ACTIVE_END_MINUTE) - (ACTIVE_START_HOUR * 60 + ACTIVE_START_MINUTE);

% Initialize transformed time and battery values for plotting
transformed_plot_times = [];
transformed_plot_batteries = [];
cp_plot_times = []; % CPプロット用の時間
cp_plot_batteries = []; % CPプロット用のバッテリー残量
cp_plot_labels = {}; % CPプロット用のラベル

% The absolute start time of the first active period (Day 1, 6:20)
first_active_period_abs_start = dateshift(RACE_DATETIME_START, 'start', 'day') + hours(ACTIVE_START_HOUR) + minutes(ACTIVE_START_MINUTE);

% Loop through each data point in sim_results to populate transformed data and CP points
for k = 1:length(sim_results.Time)
    current_sim_time = sim_results.Time(k);
    current_day_midnight = dateshift(current_sim_time, 'start', 'day');
    
    % Define the active time window for the current day
    active_window_start_abs = current_day_midnight + hours(ACTIVE_START_HOUR) + minutes(ACTIVE_START_MINUTE);
    active_window_end_abs = current_day_midnight + hours(ACTIVE_END_HOUR) + minutes(ACTIVE_END_MINUTE);
    
    % Calculate which day of the simulation this point falls on (0-indexed from RACE_DATETIME_START's midnight)
    day_offset_from_race_start = floor(days(current_day_midnight - dateshift(RACE_DATETIME_START, 'start', 'day')));
    
    % Calculate time within the current day's active period
    time_within_day_active = minutes(current_sim_time - active_window_start_abs);
    
    % Calculate the transformed time: sum of all previous full active periods + time within current active period
    current_transformed_time = day_offset_from_race_start * ACTIVE_PERIOD_DURATION_MINUTES + time_within_day_active;

    % Check if the current point is within the active window for plotting the main line
    if current_sim_time >= active_window_start_abs && current_sim_time <= active_window_end_abs
        transformed_plot_times = [transformed_plot_times; current_transformed_time];
        transformed_plot_batteries = [transformed_plot_batteries; sim_results.Battery_Wh(k)];
    end

    % Check for CP arrival events
    if contains(sim_results.Event{k}, 'CP') && contains(sim_results.Event{k}, '到達')
        % Only add CP marker if it falls within the active plotting window
        if current_sim_time >= active_window_start_abs && current_sim_time <= active_window_end_abs
            cp_plot_times = [cp_plot_times; current_transformed_time];
            cp_plot_batteries = [cp_plot_batteries; sim_results.Battery_Wh(k)];
            % Extract CP number from the event string for the label
            cp_num_str = regexp(sim_results.Event{k}, 'CP(\d+)', 'tokens', 'once');
            if ~isempty(cp_num_str)
                cp_plot_labels = [cp_plot_labels; sprintf('CP%s', cp_num_str{1})];
            else
                cp_plot_labels = [cp_plot_labels; 'CP']; % Fallback label
            end
        end
    end
end

% Now, plot the transformed data
figure('Name', 'ソーラーカーレース シミュレーション結果 (v9.3)', 'Position', [100, 100, 1600, 700]);
hold on; grid on;

% Draw patches for background colors using transformed time
cumulative_patch_duration = 0;
for day_idx = 0:RACE_DURATION_DAYS-1
    % Transformed time for this day's active start
    transformed_day_start_active = cumulative_patch_duration;
    
    % Transformed time for this day's race start
    transformed_race_start = transformed_day_start_active + minutes(hours(8) - (hours(ACTIVE_START_HOUR) + minutes(ACTIVE_START_MINUTE)));
    
    % Transformed time for this day's race end
    transformed_race_end = transformed_day_start_active + minutes(hours(17) - (hours(ACTIVE_START_HOUR) + minutes(ACTIVE_START_MINUTE)));
    
    % Transformed time for this day's evening charge end
    transformed_evening_charge_end = transformed_day_start_active + minutes(hours(ACTIVE_END_HOUR) + minutes(ACTIVE_END_MINUTE) - (hours(ACTIVE_START_HOUR) + minutes(ACTIVE_START_MINUTE)));

    % Morning/Evening Charge Patch
    patch([transformed_day_start_active, transformed_race_start, transformed_race_start, transformed_day_start_active], ...
          [0, 0, BATTERY_CAPACITY_WH*1.1, BATTERY_CAPACITY_WH*1.1], ...
          [0.8 0.95 1], 'EdgeColor', 'none', 'FaceAlpha', 0.7, 'DisplayName', '朝/夕充電');
    
    patch([transformed_race_end, transformed_evening_charge_end, transformed_evening_charge_end, transformed_race_end], ...
          [0, 0, BATTERY_CAPACITY_WH*1.1, BATTERY_CAPACITY_WH*1.1], ...
          [0.8 0.95 1], 'EdgeColor', 'none', 'FaceAlpha', 0.7, 'HandleVisibility', 'off'); % Hide from legend
    
    % Race Time Patch
    patch([transformed_race_start, transformed_race_end, transformed_race_end, transformed_race_start], ...
          [0, 0, BATTERY_CAPACITY_WH*1.1, BATTERY_CAPACITY_WH*1.1], [1 1 0.8], 'EdgeColor', 'none', 'FaceAlpha', 0.7, 'DisplayName', 'レース時間');
    
    cumulative_patch_duration = cumulative_patch_duration + ACTIVE_PERIOD_DURATION_MINUTES;
end

% Plot the battery level line on top of the patches
plot(transformed_plot_times, transformed_plot_batteries, 'b-', 'LineWidth', 2.5, 'DisplayName', 'バッテリー残量');

% Add vertical lines for race start/end on the transformed axis
cumulative_line_duration = 0;
for day_idx = 0:RACE_DURATION_DAYS-1
    transformed_race_start_line = cumulative_line_duration + minutes(hours(8) - (hours(ACTIVE_START_HOUR) + minutes(ACTIVE_START_MINUTE)));
    transformed_race_end_line = cumulative_line_duration + minutes(hours(17) - (hours(ACTIVE_START_HOUR) + minutes(ACTIVE_START_MINUTE)));
    
    xline(transformed_race_start_line, 'k--', 'HandleVisibility','off');
    xline(transformed_race_end_line, 'k--', 'HandleVisibility','off');
    
    cumulative_line_duration = cumulative_line_duration + ACTIVE_PERIOD_DURATION_MINUTES;
end

% Plot CP markers
if ~isempty(cp_plot_times)
    plot(cp_plot_times, cp_plot_batteries, 'ro', 'MarkerSize', 8, 'LineWidth', 1.5, 'DisplayName', 'CP到達');
    % Optionally add text labels for CPs
    for cp_i = 1:length(cp_plot_times)
        text(cp_plot_times(cp_i), cp_plot_batteries(cp_i) + BATTERY_CAPACITY_WH*0.03, cp_plot_labels{cp_i}, ...
             'HorizontalAlignment', 'center', 'VerticalAlignment', 'bottom', 'FontSize', 8, 'Color', 'r');
    end
end


% Add goal line if reached
if goal_reached
    % Find the transformed time corresponding to goal_time
    goal_day_num = floor(days(goal_time - dateshift(RACE_DATETIME_START, 'start', 'day')));
    goal_time_relative_to_day_active_start = minutes(goal_time - (dateshift(RACE_DATETIME_START, 'start', 'day') + days(goal_day_num) + hours(ACTIVE_START_HOUR) + minutes(ACTIVE_START_MINUTE)));
    transformed_goal_time = goal_day_num * ACTIVE_PERIOD_DURATION_MINUTES + goal_time_relative_to_day_active_start;
    
    xline(transformed_goal_time, 'r-', 'LineWidth', 2.5, 'DisplayName', sprintf('Goal: %s', datestr(goal_time, 'HH:MM')));
end

title(sprintf('バッテリー残量推移（%d日間・mghベースモデル）', RACE_DURATION_DAYS), 'FontSize', 16);
xlabel('日時', 'FontSize', 12);
ylabel('バッテリー残量 [Wh]', 'FontSize', 12);
ylim([0, BATTERY_CAPACITY_WH * 1.05]);

% Set x-axis ticks and labels
x_ticks_plot = [];
x_labels_plot = {};
cumulative_tick_duration = 0;

% Add initial tick for the very start of the plot
x_ticks_plot = [x_ticks_plot, 0];
x_labels_plot = [x_labels_plot, datestr(first_active_period_abs_start, 'mm/dd HH:MM')];

for day_idx = 0:RACE_DURATION_DAYS-1
    current_day_midnight = dateshift(RACE_DATETIME_START, 'start', 'day') + days(day_idx);
    
    % Transformed time for Race Start (8:00)
    t_race_start_transformed = cumulative_tick_duration + minutes(hours(8) - (hours(ACTIVE_START_HOUR) + minutes(ACTIVE_START_MINUTE)));
    x_ticks_plot = [x_ticks_plot, t_race_start_transformed];
    x_labels_plot = [x_labels_plot, datestr(current_day_midnight + hours(8), 'HH:MM')];
    
    % Transformed time for Race End (17:00)
    t_race_end_transformed = cumulative_tick_duration + minutes(hours(17) - (hours(ACTIVE_START_HOUR) + minutes(ACTIVE_START_MINUTE)));
    x_ticks_plot = [x_ticks_plot, t_race_end_transformed];
    x_labels_plot = [x_labels_plot, datestr(current_day_midnight + hours(17), 'HH:MM')];

    % Transformed time for Evening Charge End (19:10)
    t_ec_end_transformed = cumulative_tick_duration + minutes(hours(ACTIVE_END_HOUR) + minutes(ACTIVE_END_MINUTE) - (hours(ACTIVE_START_HOUR) + minutes(ACTIVE_START_MINUTE)));
    x_ticks_plot = [x_ticks_plot, t_ec_end_transformed];
    x_labels_plot = [x_labels_plot, datestr(current_day_midnight + hours(ACTIVE_END_HOUR) + minutes(ACTIVE_END_MINUTE), 'HH:MM')];

    % Add a label for the start of the next day's active period (if not the last day)
    if day_idx < RACE_DURATION_DAYS - 1
        next_day_active_start_abs = dateshift(RACE_DATETIME_START, 'start', 'day') + days(day_idx+1) + hours(ACTIVE_START_HOUR) + minutes(ACTIVE_START_MINUTE);
        t_next_day_active_start_transformed = cumulative_tick_duration + ACTIVE_PERIOD_DURATION_MINUTES;
        x_ticks_plot = [x_ticks_plot, t_next_day_active_start_transformed];
        x_labels_plot = [x_labels_plot, datestr(next_day_active_start_abs, 'mm/dd HH:MM')];
    end
    
    cumulative_tick_duration = cumulative_tick_duration + ACTIVE_PERIOD_DURATION_MINUTES;
end

% Ensure unique and sorted ticks
[x_ticks_plot, unique_idx] = unique(x_ticks_plot);
x_labels_plot = x_labels_plot(unique_idx);

xticks(x_ticks_plot);
xticklabels(x_labels_plot);
xtickangle(30);

% Set xlim based on the transformed time range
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
    
    % interp1の'nearest'オプションは、データ範囲外でNaNを返す可能性があるため、
    % 'extrap'オプションを追加して外挿を許可する。
    gen_before = interp1(cp_solar_data{idx_before}.DateTime, cp_solar_data{idx_before}.Power_Wh_per_step, current_time, 'nearest', 'extrap');
    gen_after = interp1(cp_solar_data{idx_after}.DateTime, cp_solar_data{idx_after}.Power_Wh_per_step, current_time, 'nearest', 'extrap');
    
    % NaNチェックとゼロ以下にならないようにする
    if isnan(gen_before), gen_before = 0; end
    if isnan(gen_after), gen_after = 0; end 

    generation_wh = max(0, weight_before * gen_before + weight_after * gen_after);
end

function [speed_kmh, consumption_wh] = calculateOptimalSpeed(available_energy_wh, current_distance_km, route_table, vehicle, g, step_minutes)
    MIN_DESIRED_SPEED_KMH = 80; % ユーザーの要望による最低目標時速を80km/hに設定 (元の値に戻しました)
    MIN_DESIRED_SPEED_MS = MIN_DESIRED_SPEED_KMH / 3.6; % m/s 変換
    MAX_PHYSICAL_SPEED_MS = 100 / 3.6; % 物理的な最大速度 (約100 km/h)

    % 補機電力のみで走行する場合
    if available_energy_wh <= vehicle.P_aux_w * (step_minutes/60)
        speed_kmh = 0;
        consumption_wh = vehicle.P_aux_w * (step_minutes/60);
        return;
    end

    consumption_func = @(v_ms) calculateConsumptionAtSpeed(v_ms * 3.6, current_distance_km, route_table, vehicle, g, step_minutes);
    target_func = @(v_ms) consumption_func(v_ms) - available_energy_wh;

    % まず、最低目標速度 (80km/h) を達成できるかチェック
    energy_for_min_desired_speed = consumption_func(MIN_DESIRED_SPEED_MS);

    v_ms_optimal = 0; % 初期化

    if available_energy_wh >= energy_for_min_desired_speed
        % 最低目標速度を達成できる場合、その速度を探索の下限として最適速度を探す
        try
            v_ms_optimal = fzero(target_func, [MIN_DESIRED_SPEED_MS, MAX_PHYSICAL_SPEED_MS], optimset('Display', 'off'));
        catch
            % fzeroが解を見つけられない場合（例: 常にエネルギーが余る場合）
            % その場合は、物理的な最大速度で走行すると仮定
            v_ms_optimal = MAX_PHYSICAL_SPEED_MS; 
        end
    else
        % 最低目標速度を達成できない場合、利用可能なエネルギーで可能な最大速度を探す
        try
            v_ms_optimal = fzero(target_func, [0, MAX_PHYSICAL_SPEED_MS], optimset('Display', 'off'));
        catch
            % fzeroが解を見つけられない場合（例: エネルギーが少なすぎて0になる場合など）
            v_ms_optimal = 0;
        end
    end
    
    % 負の値や非実数値を防ぐ
    if ~isreal(v_ms_optimal) || v_ms_optimal < 0
        v_ms_optimal = 0;
    end

    speed_kmh = v_ms_optimal * 3.6;
    consumption_wh = consumption_func(v_ms_optimal);
end

% --- ★★★ v9.3 全面改訂: 勾配消費をP_slope = m * g * sin(theta) * V で計算 ★★★ ---
function consumption_wh = calculateConsumptionAtSpeed(speed_kmh, current_distance_km, route_table, vehicle, g, step_minutes)
    v_ms = speed_kmh / 3.6;
    P_aux_wh = vehicle.P_aux_w * (step_minutes / 60);

    if speed_kmh <= 0
        consumption_wh = P_aux_wh;
        return;
    end
    
    % --- Step 1: 走行抵抗（空気抵抗＋転がり抵抗）によるエネルギー消費を計算 ---
    F_air = 0.5 * vehicle.rho * vehicle.Cd * vehicle.A * v_ms^2;
    F_roll = vehicle.Crr * vehicle.mass * g; % cos(atan(gradient))は1と近似
    F_driving_resistance = F_air + F_roll;
    
    required_torque = F_driving_resistance * vehicle.wheel_radius;
    P_motor_out_driving = F_driving_resistance * v_ms;
    motor_rpm = (v_ms / (2 * pi * vehicle.wheel_radius)) * 60;
    motor_current = required_torque / vehicle.K_t;
    P_copper_loss = motor_current^2 * vehicle.R_coil;
    P_iron_loss = vehicle.K_iron * motor_rpm^2;
    P_mech_loss = vehicle.P_mech_loss;
    
    P_motor_in_driving = P_motor_out_driving + P_copper_loss + P_iron_loss + P_mech_loss;
    P_inverter_in_driving = P_motor_in_driving / vehicle.eta_inverter;
    
    driving_consumption_wh = P_inverter_in_driving * (step_minutes / 60);

    % --- Step 2 & 3: 勾配抵抗によるエネルギー消費を計算 (P_slope = m * g * sin(theta) * V) ---
    distance_moved_m = v_ms * (step_minutes * 60);
    
    min_route_dist = min(route_table.distance_km);
    max_route_dist = max(route_table.distance_km);

    current_distance_for_interp = max(min_route_dist, min(max_route_dist, current_distance_km));
    start_elev = interp1(route_table.distance_km, route_table.elevation_m, current_distance_for_interp, 'linear', 'extrap');
    
    end_distance_for_interp = max(min_route_dist, min(max_route_dist, current_distance_km + (distance_moved_m/1000)));
    end_elev = interp1(route_table.distance_km, route_table.elevation_m, end_distance_for_interp, 'linear', 'extrap');
    
    elevation_change_m = end_elev - start_elev;
    
    P_slope_wh = 0; % Initialize slope energy consumption for the step

    % 走行距離が0でない場合、かつ上り坂の場合のみ勾配消費を計算
    if distance_moved_m > 0 && elevation_change_m > 0 
        % sin(theta) = 標高変化 / 水平移動距離
        % 小角度近似では、水平移動距離は実際の移動距離 (distance_moved_m) とほぼ同じとみなせる
        sin_theta = elevation_change_m / distance_moved_m;
        
        % P_slope = m * g * sin(theta) * V (単位: ワット)
        P_slope_watts = vehicle.mass * g * sin_theta * v_ms;
        
        % ワットをWhに変換 (ステップ時間あたりのエネルギー消費)
        P_slope_wh = P_slope_watts * (step_minutes / 60);
    end
    % 下り坂 (elevation_change_m <= 0) の場合、P_slope_wh は初期値の 0 のまま (回生なし)

    % --- Step 4: 総消費エネルギーを合算 ---
    % (走行抵抗消費) + (勾配抵抗消費) + (補機消費)
    consumption_wh = driving_consumption_wh + P_slope_wh + P_aux_wh;
end