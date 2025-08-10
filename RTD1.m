function solarCarRaceMonitor_Complete()
% ソーラーカー完全統合システム
% paste.txtシミュレーション + リアルタイムCSVデータ統合版
%
% 機能:
% 1. paste.txtスタイル完全シミュレーション実行
% 2. シミュレーション結果でベースグラフ生成
% 3. リアルタイムCSVデータを重ね合わせ
% 4. 3画面同時更新

%% 初期化
close all; clc;
fprintf('=== ソーラーカー完全統合システム（paste.txt + リアルタイム） ===\n');

% グローバル変数
global sim_results vehicle params handles raceData

%% Step 1: paste.txtスタイル完全シミュレーション実行
fprintf('\n=== Step 1: paste.txtシミュレーション実行 ===\n');
[sim_results, vehicle, simulation_params] = runPasteStyleSimulation();

%% Step 2: パラメータ設定
params = struct();
params.updateInterval = 60; % 更新間隔[秒]
params.numDays = 6;
params.csvFiles = {'DAY1.csv', 'DAY2.csv', 'DAY3.csv', 'DAY4.csv', 'DAY5.csv', 'DAY6.csv'};

% paste.txtパラメータ統合
params.BATTERY_CAPACITY_WH = simulation_params.BATTERY_CAPACITY_WH;
params.GOAL_DISTANCE_KM = simulation_params.GOAL_DISTANCE_KM;
params.ACTIVE_START_HOUR = simulation_params.ACTIVE_START_HOUR;
params.ACTIVE_START_MINUTE = simulation_params.ACTIVE_START_MINUTE;
params.ACTIVE_END_HOUR = simulation_params.ACTIVE_END_HOUR;
params.ACTIVE_END_MINUTE = simulation_params.ACTIVE_END_MINUTE;
params.ACTIVE_PERIOD_DURATION_MINUTES = simulation_params.ACTIVE_PERIOD_DURATION_MINUTES;
params.RACE_DURATION_DAYS = simulation_params.RACE_DURATION_DAYS;

% 列名定義
params.columnNames = {'Time', 'BATT_V', 'BATT_Ah', 'MT_A', 'PV_A', ...
    'MT_Ah', 'PV_Ah', 'KPH', 'Trip_km', 'Brake', ...
    'MT_duty', 'MT_type', 'MT_ccw', 'MT_hex', 'MT_vfm', ...
    'MT_temper', 'GPS_lat', 'GPS_lng', 'GPS_alt', 'GPS_time', ...
    'GPS_date', 'GPS_spd'};

% データ格納用
raceData = cell(params.numDays, 1);
currentDay = 1;
raceStartTime = simulation_params.RACE_DATETIME_START;

%% Step 3: GUI作成
fprintf('\n=== Step 2: GUI作成 ===\n');
handles = createCompleteGUI();

%% Step 4: 初期グラフ表示（シミュレーションデータ）
fprintf('\n=== Step 3: 初期グラフ表示 ===\n');
displayInitialSimulationGraphs();

%% Step 5: リアルタイム更新開始
fprintf('\n=== Step 4: リアルタイム更新開始 ===\n');
fprintf('更新間隔: %d秒\n', params.updateInterval);

% タイマー設定
t = timer('ExecutionMode', 'fixedRate', ...
         'Period', params.updateInterval, ...
         'TimerFcn', @(~,~) updateRealTimeData());
start(t);

% 初回データ読み込み
updateRealTimeData();

%% ===============================
%  メイン関数群
%% ===============================

    function [sim_results, vehicle, simulation_params] = runPasteStyleSimulation()
        % paste.txtシミュレーション完全実行
        
        fprintf('paste.txtシミュレーション開始...\n');
        
        %% 基本パラメータ設定（paste.txtから）
        total_driving_hours = 45; 
        RACE_DURATION_DAYS = 5;
        GOAL_DISTANCE_KM = 3022;
        SIM_STEP_MINUTES = 10;
        BATTERY_CAPACITY_WH = 3055.0;
        
        % 車両パラメータ
        vehicle = struct();
        vehicle.A = 0.8536; vehicle.Cd = 0.09; vehicle.mass = 210; vehicle.Crr = 0.003;
        vehicle.rho = 1.1075; vehicle.eta_inverter = 0.98; 
        vehicle.R_coil = 0.13; vehicle.K_t = 0.15; vehicle.K_iron = 0.0001;
        vehicle.P_mech_loss = 5; vehicle.wheel_radius = 0.25;
        g = 9.81;
        
        % 時間設定
        ACTIVE_START_HOUR = 6; ACTIVE_START_MINUTE = 20;
        ACTIVE_END_HOUR = 19; ACTIVE_END_MINUTE = 10;
        ACTIVE_PERIOD_DURATION_MINUTES = (ACTIVE_END_HOUR * 60 + ACTIVE_END_MINUTE) - (ACTIVE_START_HOUR * 60 + ACTIVE_START_MINUTE);
        
        %% ダミールートデータ生成（実際のファイルがない場合）
        if ~exist('route_km.csv', 'file')
            fprintf('route_km.csv が見つかりません。ダミーデータを生成します。\n');
            distance_km = (0:10:3022)';
            latitude = -12.5 + (distance_km / 3022) * (-22); % Darwin to Adelaide
            longitude = 130.8 + (distance_km / 3022) * 7.8;
            elevation_m = 50 + 200 * sin(distance_km / 500); % 仮想標高
            route_table = table(distance_km, latitude, longitude, elevation_m);
        else
            route_table = readtable('route_km.csv');
            route_table.Properties.VariableNames = {'distance_km', 'latitude', 'longitude', 'elevation_m'};
        end
        
        %% CPデータ
        cp_distances = [0, 315, 583, 987, 1193, 1495, 1771, 2184, 2439, 2726, 3022];
        cp_names = {'st', 'cp1', 'cp2', 'cp3', 'cp4', 'cp5', 'cp6', 'cp7', 'cp8', 'cp9', 'gl'};
        
        %% ダミー発電データ生成
        fprintf('発電データを生成中...\n');
        cp_solar_data = cell(length(cp_names), 1);
        
        % シミュレーション期間設定
        RACE_DATETIME_START = datetime(2023, 10, 22, 8, 0, 0);
        sim_timeline_start = RACE_DATETIME_START - hours(2) + minutes(20); % 6:20
        sim_timeline_end = RACE_DATETIME_START + days(RACE_DURATION_DAYS-1) + hours(11) + minutes(10); % 19:10
        
        for i = 1:length(cp_names)
            % ダミー発電データ生成
            time_vec = sim_timeline_start:minutes(SIM_STEP_MINUTES):sim_timeline_end;
            power_w = zeros(size(time_vec));
            
            for j = 1:length(time_vec)
                h = hour(time_vec(j));
                if h >= 6 && h <= 18 % 日中のみ発電
                    base_power = 600 * sin(pi * (h - 6) / 12); % 正弦波発電パターン
                    power_w(j) = max(0, base_power + 100 * randn()); % ノイズ追加
                end
            end
            
            solar_table = table(time_vec', power_w', 'VariableNames', {'DateTime', 'Power_W'});
            solar_table.Power_Wh_per_step = solar_table.Power_W * 6 * 0.254 * (SIM_STEP_MINUTES/60);
            cp_solar_data{i} = solar_table;
        end
        
        %% シミュレーション実行（paste.txtアルゴリズム）
        fprintf('シミュレーション計算中...\n');
        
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
        
        sim_timeline = sim_timeline_start:minutes(SIM_STEP_MINUTES):sim_timeline_end;
        
        for i = 1:length(sim_timeline)
            current_time = sim_timeline(i);
            h = hour(current_time); m = minute(current_time);
            
            % 時間帯判定
            is_race_time = (h >= 8 && h <= 17 && (h < 17 || m == 0));
            is_morning_charge = (h == 6 && m >= 20) || (h == 7 && m <= 50);
            is_evening_charge = (h == 17 && m >= 10) || (h == 18) || (h == 19 && m <= 10);
            
            if cp_stop_timer_minutes > 0
                cp_stop_timer_minutes = cp_stop_timer_minutes - SIM_STEP_MINUTES;
                if cp_stop_timer_minutes <= 0, is_leaving_cp = true; end
            end
            
            % 日割り予算リセット
            if (h == 8 && m == 0) || is_leaving_cp
                day_of_race = floor(days(current_time - RACE_DATETIME_START)) + 1;
                remaining_days = RACE_DURATION_DAYS - day_of_race + 1;
                if remaining_days <= 0, remaining_days = 1; end
                
                daily_battery_consumption_target_wh = current_battery_wh / remaining_days;
                cumulative_battery_consumption_wh = 0;
                
                if is_leaving_cp
                    is_leaving_cp = false;
                end
            end
            
            % 発電量計算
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
                    
                    % ゴール判定
                    if current_distance_km >= GOAL_DISTANCE_KM && ~goal_reached
                        goal_reached = true;
                        goal_time = current_time;
                        final_battery_at_goal = current_battery_wh;
                        current_distance_km = GOAL_DISTANCE_KM;
                        strategy_state = "GOAL!";
                    end
                    
                    % CP到達判定
                    for cp_idx = 2:10
                        if ~cp_passed_flags(cp_idx) && prev_distance_km < cp_distances(cp_idx) && current_distance_km >= cp_distances(cp_idx)
                            cp_passed_flags(cp_idx) = true;
                            cp_stop_timer_minutes = 30;
                            strategy_state = sprintf('%s到達', upper(cp_names{cp_idx}));
                            break;
                        end
                    end
                end
            else
                current_battery_wh = min(BATTERY_CAPACITY_WH, current_battery_wh + step_generation_wh);
                step_consumption_wh = 0;
            end
            
            new_row = {current_time, current_battery_wh, current_distance_km, actual_speed_kmh, step_generation_wh, step_consumption_wh, strategy_state};
            sim_results = [sim_results; new_row];
            
            if goal_reached, break; end
        end
        
        sim_results.Properties.VariableNames = {'Time', 'Battery_Wh', 'Distance_km', 'Speed_kmh', 'Generation_Wh', 'Consumption_Wh', 'Event'};
        
        % シミュレーションパラメータ返却
        simulation_params = struct();
        simulation_params.BATTERY_CAPACITY_WH = BATTERY_CAPACITY_WH;
        simulation_params.GOAL_DISTANCE_KM = GOAL_DISTANCE_KM;
        simulation_params.ACTIVE_START_HOUR = ACTIVE_START_HOUR;
        simulation_params.ACTIVE_START_MINUTE = ACTIVE_START_MINUTE;
        simulation_params.ACTIVE_END_HOUR = ACTIVE_END_HOUR;
        simulation_params.ACTIVE_END_MINUTE = ACTIVE_END_MINUTE;
        simulation_params.ACTIVE_PERIOD_DURATION_MINUTES = ACTIVE_PERIOD_DURATION_MINUTES;
        simulation_params.RACE_DURATION_DAYS = RACE_DURATION_DAYS;
        simulation_params.RACE_DATETIME_START = RACE_DATETIME_START;
        
        fprintf('シミュレーション完了: %d データポイント生成\n', height(sim_results));
        if goal_reached
            fprintf('ゴール到達: %s\n', datestr(goal_time, 'yyyy/mm/dd HH:MM'));
        end
    end

    function handles = createCompleteGUI()
        % 完全統合GUI作成
        handles.fig = figure('Name', 'ソーラーカー完全統合システム（paste.txt + リアルタイム）', ...
                            'Position', [50, 50, 1600, 900], ...
                            'CloseRequestFcn', @closeSystem);
        
        % 上部: paste.txtスタイル完全グラフ
        handles.ax1 = subplot(2, 2, [1, 2]);
        title(sprintf('バッテリー残量推移（%d日間・完全統合版）', params.RACE_DURATION_DAYS), 'FontSize', 16);
        xlabel('日時', 'FontSize', 12);
        ylabel('バッテリー残量 [Wh]', 'FontSize', 12);
        hold on; grid on;
        
        % 左下: 今日の詳細
        handles.ax2 = subplot(2, 2, 3);
        title('今日の詳細推移', 'FontSize', 12, 'FontWeight', 'bold');
        xlabel('時間'); ylabel('バッテリー残量 [Wh]');
        grid on; hold on;
        
        % 右下: 速度-Duty
        handles.ax3 = subplot(2, 2, 4);
        title('速度 vs Duty比', 'FontSize', 12, 'FontWeight', 'bold');
        xlabel('速度 [km/h]'); ylabel('Duty比 [%]');
        grid on; hold on;
        
        % ステータス表示
        handles.statusText = annotation('textbox', [0.02, 0.96, 0.96, 0.03], ...
                                       'String', 'シミュレーション完了 - リアルタイム待機中', ...
                                       'FontSize', 10, 'FontWeight', 'bold', ...
                                       'BackgroundColor', [0.9, 0.9, 0.9], ...
                                       'EdgeColor', 'black');
        
        % 指示表示
        handles.instructionText = annotation('textbox', [0.02, 0.01, 0.96, 0.03], ...
                                            'String', 'システム準備完了', ...
                                            'FontSize', 12, 'FontWeight', 'bold', ...
                                            'BackgroundColor', [0.8, 1, 0.8], ...
                                            'EdgeColor', 'green');
    end

    function displayInitialSimulationGraphs()
        % 初期シミュレーショングラフ表示
        
        fprintf('paste.txtスタイルグラフを生成中...\n');
        
        %% 上部グラフ: paste.txtスタイル完全再現
        axes(handles.ax1);
        cla(handles.ax1);
        hold(handles.ax1, 'on');
        
        % paste.txtスタイル時間変換とデータ抽出
        [transformed_plot_times, transformed_plot_batteries, cp_plot_times, cp_plot_batteries, cp_plot_labels] = ...
            processPasteStyleData(sim_results, params);
        
        % 背景色パッチ描画
        drawPasteStylePatches(handles.ax1, params);
        
        % スムージング適用
        smoothed_batteries = applyPasteStyleSmoothing(transformed_plot_times, transformed_plot_batteries, params);
        
        % メインラインプロット
        if ~isempty(transformed_plot_times)
            plot(handles.ax1, transformed_plot_times, smoothed_batteries, 'b-', ...
                 'LineWidth', 2.5, 'DisplayName', 'バッテリー残量（シミュレーション）');
        end
        
        % CPマーカープロット
        if ~isempty(cp_plot_times)
            plot(handles.ax1, cp_plot_times, cp_plot_batteries, 'ro', ...
                 'MarkerSize', 8, 'LineWidth', 1.5, 'DisplayName', 'CP到達');
            
            for cp_i = 1:length(cp_plot_times)
                text(handles.ax1, cp_plot_times(cp_i), ...
                     cp_plot_batteries(cp_i) + params.BATTERY_CAPACITY_WH*0.03, ...
                     cp_plot_labels{cp_i}, 'HorizontalAlignment', 'center', ...
                     'VerticalAlignment', 'bottom', 'FontSize', 8, 'Color', 'r');
            end
        end
        
        % ゴールライン
        goal_idx = contains(sim_results.Event, 'GOAL');
        if any(goal_idx)
            goal_data = sim_results(goal_idx, :);
            goal_transformed_time = transformTimePasteStyle(goal_data.Time(1), params);
            xline(handles.ax1, goal_transformed_time, 'r-', 'LineWidth', 2.5, ...
                  'DisplayName', sprintf('Goal: %s', datestr(goal_data.Time(1), 'HH:MM')));
        end
        
        % 軸設定
        setupPasteStyleAxes(handles.ax1, params);
        
        fprintf('初期グラフ表示完了\n');
    end

    function updateRealTimeData()
        % リアルタイムCSVデータ更新
        
        try
            currentTime = datetime('now');
            daysSinceStart = days(currentTime - raceStartTime);
            currentDay = min(6, max(1, floor(daysSinceStart) + 1));
            
            % CSVデータ読み込み試行
            [success, todayData] = loadCSVData(currentDay);
            
            if success
                % リアルタイムデータを上部グラフに重ね合わせ
                updateRealTimeOverlay(todayData, currentDay);
                
                % 下部グラフ更新
                updateDetailGraphs(todayData, currentDay);
                
                fprintf('[%s] リアルタイム更新: DAY%d\n', ...
                        datestr(currentTime, 'HH:MM:SS'), currentDay);
            else
                fprintf('[%s] CSVファイル待機中: DAY%d\n', ...
                        datestr(currentTime, 'HH:MM:SS'), currentDay);
            end
            
        catch ME
            fprintf('リアルタイム更新エラー: %s\n', ME.message);
        end
    end

    function [success, todayData] = loadCSVData(dayNum)
        % CSVデータ読み込み
        
        success = false;
        todayData = [];
        
        try
            csvFile = params.csvFiles{dayNum};
            
            if ~exist(csvFile, 'file')
                return; % ファイルなし - エラーメッセージなし
            end
            
            rawData = readtable(csvFile);
            
            if width(rawData) == length(params.columnNames)
                rawData.Properties.VariableNames = params.columnNames;
            else
                return; % 列数不一致
            end
            
            % データ前処理
            todayData = preprocessCSVData(rawData);
            raceData{dayNum} = todayData;
            success = true;
            
        catch
            % エラー時は静かに失敗
        end
    end

    function processedData = preprocessCSVData(rawData)
        % CSVデータ前処理
        
        processedData = rawData;
        
        % 時刻変換
        if iscell(processedData.Time)
            processedData.Time = datetime(processedData.Time, 'InputFormat', 'auto');
        end
        
        % バッテリーWh計算
        processedData.BATT_Wh = (0.0018*(processedData.BATT_Ah.*6/5).^3 + ...
                                0.1401*(processedData.BATT_Ah.*6/5).^2 + ...
                                104.35*(processedData.BATT_Ah.*6/5) - 5.2394) * ...
                                (5/6) * (25/31);
        
        % 距離データ
        if any(strcmp(processedData.Properties.VariableNames, 'Trip_km'))
            processedData.Distance_km = processedData.Trip_km;
        else
            dt_hours = 1/60;
            processedData.Distance_km = cumsum([0; processedData.KPH(1:end-1) * dt_hours]);
        end
        
        % 時間変換
        processedData.Transformed_Time = zeros(height(processedData), 1);
        for i = 1:height(processedData)
            processedData.Transformed_Time(i) = transformTimePasteStyle(processedData.Time(i), params);
        end
        
        % Duty比計算
        processedData.Duty_Calculated = zeros(height(processedData), 1);
        for i = 1:height(processedData)
            try
                speed_kmh = processedData.KPH(i);
                fieldCore = processedData.MT_vfm(i);
                battVoltage = processedData.BATT_V(i);
                
                if ~isnan(speed_kmh) && ~isnan(fieldCore) && ~isnan(battVoltage)
                    processedData.Duty_Calculated(i) = calculateDutyRatio(speed_kmh, fieldCore, battVoltage);
                end
            catch
                processedData.Duty_Calculated(i) = NaN;
            end
        end
        
        % 異常値除去
        validIdx = (processedData.BATT_V > 80) & (processedData.BATT_V < 150) & ...
                   (processedData.KPH >= 0) & (processedData.KPH <= 150);
        processedData = processedData(validIdx, :);
    end

    function updateRealTimeOverlay(todayData, dayNum)
        % リアルタイムデータオーバーレイ
        
        if isempty(todayData)
            return;
        end
        
        axes(handles.ax1);
        
        % 既存のリアルタイムラインを削除
        realtime_lines = findobj(handles.ax1, 'DisplayName', 'リアルタイムデータ');
        delete(realtime_lines);
        
        % リアルタイムデータプロット
        plot(handles.ax1, todayData.Transformed_Time, todayData.BATT_Wh, ...
             'g-', 'LineWidth', 3, 'DisplayName', 'リアルタイムデータ');
        
        legend(handles.ax1, 'show', 'Location', 'southwest', 'FontSize', 10);
    end

    function updateDetailGraphs(todayData, dayNum)
        % 詳細グラフ更新
        
        if isempty(todayData)
            return;
        end
        
        %% 左下: 今日の詳細
        axes(handles.ax2);
        cla(handles.ax2);
        
        h = hour(todayData.Time);
        morning_idx = (h >= 6 & h < 8);
        race_idx = (h >= 8 & h < 17);
        evening_idx = (h >= 17 & h < 20);
        
        if any(morning_idx)
            plot(handles.ax2, todayData.Time(morning_idx), todayData.BATT_Wh(morning_idx), ...
                 'b-', 'LineWidth', 2, 'DisplayName', '朝充電');
        end
        if any(race_idx)
            plot(handles.ax2, todayData.Time(race_idx), todayData.BATT_Wh(race_idx), ...
                 'r-', 'LineWidth', 3, 'DisplayName', 'レース');
        end
        if any(evening_idx)
            plot(handles.ax2, todayData.Time(evening_idx), todayData.BATT_Wh(evening_idx), ...
                 'g-', 'LineWidth', 2, 'DisplayName', '夕充電');
        end
        
        title(handles.ax2, sprintf('DAY%d 詳細推移', dayNum), 'FontSize', 12);
        legend(handles.ax2, 'show');
        grid(handles.ax2, 'on');
        
        %% 右下: 速度-Duty
        axes(handles.ax3);
        cla(handles.ax3);
        
        validIdx = ~isnan(todayData.Duty_Calculated) & ~isnan(todayData.KPH);
        if any(validIdx)
            scatter(handles.ax3, todayData.KPH(validIdx), todayData.Duty_Calculated(validIdx), ...
                   40, todayData.BATT_V(validIdx), 'filled');
            
            speed_range = 50:5:120;
            ideal_duty = arrayfun(@(s) calculateDutyRatio(s, 3, 105), speed_range);
            plot(handles.ax3, speed_range, ideal_duty, 'r--', 'LineWidth', 2, 'DisplayName', '理想');
            
            colorbar(handles.ax3);
            legend(handles.ax3, 'show');
        end
        
        title(handles.ax3, '速度 vs Duty比');
        xlim(handles.ax3, [40, 130]); ylim(handles.ax3, [0, 80]);
        grid(handles.ax3, 'on');
        
        % ステータス更新
        latestBatt = todayData.BATT_Wh(end);
        latestSpeed = todayData.KPH(end);
        statusStr = sprintf('DAY%d - バッテリー:%.0fWh, 速度:%.1fkm/h', ...
                           dayNum, latestBatt, latestSpeed);
        set(handles.statusText, 'String', statusStr);
    end

%% ===============================
%  paste.txtスタイル処理関数群
%% ===============================

    function [transformed_times, batteries, cp_times, cp_batteries, cp_labels] = processPasteStyleData(sim_data, params)
        % paste.txtスタイルデータ処理
        
        transformed_times = [];
        batteries = [];
        cp_times = [];
        cp_batteries = [];
        cp_labels = {};
        
        for k = 1:height(sim_data)
            current_sim_time = sim_data.Time(k);
            current_day_midnight = dateshift(current_sim_time, 'start', 'day');
            
            % アクティブウィンドウ定義
            active_window_start_abs = current_day_midnight + hours(params.ACTIVE_START_HOUR) + minutes(params.ACTIVE_START_MINUTE);
            active_window_end_abs = current_day_midnight + hours(params.ACTIVE_END_HOUR) + minutes(params.ACTIVE_END_MINUTE);
            
            % アクティブウィンドウ内チェック
            if current_sim_time >= active_window_start_abs && current_sim_time <= active_window_end_abs
                transformed_time = transformTimePasteStyle(current_sim_time, params);
                transformed_times = [transformed_times; transformed_time];
                batteries = [batteries; sim_data.Battery_Wh(k)];
                
                % CP到達イベントチェック
                if contains(sim_data.Event{k}, 'CP') && contains(sim_data.Event{k}, '到達')
                    cp_times = [cp_times; transformed_time];
                    cp_batteries = [cp_batteries; sim_data.Battery_Wh(k)];
                    
                    cp_name_match = regexp(sim_data.Event{k}, '(CP\d+)', 'tokens', 'once');
                    if ~isempty(cp_name_match)
                        cp_labels = [cp_labels; cp_name_match{1}];
                    else
                        cp_labels = [cp_labels; 'CP'];
                    end
                end
            end
        end
    end

    function transformed_time = transformTimePasteStyle(current_time, params)
        % paste.txtスタイル時間変換
        
        current_day_midnight = dateshift(current_time, 'start', 'day');
        race_start_midnight = dateshift(raceStartTime, 'start', 'day');
        
        day_offset_from_race_start = floor(days(current_day_midnight - race_start_midnight));
        
        active_window_start_abs = current_day_midnight + hours(params.ACTIVE_START_HOUR) + minutes(params.ACTIVE_START_MINUTE);
        time_within_day_active = minutes(current_time - active_window_start_abs);
        
        transformed_time = day_offset_from_race_start * params.ACTIVE_PERIOD_DURATION_MINUTES + time_within_day_active;
    end

    function drawPasteStylePatches(ax, params)
        % paste.txtスタイル背景パッチ
        
        cumulative_patch_duration = 0;
        
        for day_idx = 0:(params.RACE_DURATION_DAYS-1)
            transformed_morning_charge_start = cumulative_patch_duration;
            
            transformed_morning_charge_end = transformed_morning_charge_start + ...
                minutes(hours(7) + minutes(50) - (hours(params.ACTIVE_START_HOUR) + minutes(params.ACTIVE_START_MINUTE)));
            
            transformed_race_start = transformed_morning_charge_start + ...
                minutes(hours(8) - (hours(params.ACTIVE_START_HOUR) + minutes(params.ACTIVE_START_MINUTE)));
            
            transformed_race_end = transformed_morning_charge_start + ...
                minutes(hours(17) - (hours(params.ACTIVE_START_HOUR) + minutes(params.ACTIVE_START_MINUTE)));
            
            transformed_evening_charge_start = transformed_morning_charge_start + ...
                minutes(hours(17) + minutes(10) - (hours(params.ACTIVE_START_HOUR) + minutes(params.ACTIVE_START_MINUTE)));
            
            transformed_evening_charge_end = transformed_morning_charge_start + ...
                minutes(hours(params.ACTIVE_END_HOUR) + minutes(params.ACTIVE_END_MINUTE) - ...
                       (hours(params.ACTIVE_START_HOUR) + minutes(params.ACTIVE_START_MINUTE)));
            
            y_max = params.BATTERY_CAPACITY_WH * 1.1;
            
            % 朝充電（青）
            patch(ax, [transformed_morning_charge_start, transformed_morning_charge_end, ...
                      transformed_morning_charge_end, transformed_morning_charge_start], ...
                  [0, 0, y_max, y_max], [0.8 0.95 1], 'EdgeColor', 'none', ...
                  'FaceAlpha', 0.7, 'DisplayName', '朝充電(6:20-7:50)');
            
            % レース時間（黄）
            patch(ax, [transformed_race_start, transformed_race_end, ...
                      transformed_race_end, transformed_race_start], ...
                  [0, 0, y_max, y_max], [1 1 0.8], 'EdgeColor', 'none', ...
                  'FaceAlpha', 0.7, 'DisplayName', 'レース(8:00-17:00)');
            
            % 夕充電（青）
            patch(ax, [transformed_evening_charge_start, transformed_evening_charge_end, ...
                      transformed_evening_charge_end, transformed_evening_charge_start], ...
                  [0, 0, y_max, y_max], [0.8 0.95 1], 'EdgeColor', 'none', ...
                  'FaceAlpha', 0.7, 'HandleVisibility', 'off');
            
            cumulative_patch_duration = cumulative_patch_duration + params.ACTIVE_PERIOD_DURATION_MINUTES;
        end
    end

    function smoothed_batteries = applyPasteStyleSmoothing(transformed_times, batteries, params)
        % paste.txtスタイルスムージング
        
        smoothed_batteries = batteries;
        window_size = 10;
        
        cumulative_duration_for_smoothing = 0;
        
        for day_idx = 0:(params.RACE_DURATION_DAYS-1)
            transformed_day_start_active = cumulative_duration_for_smoothing;
            transformed_race_start_time = transformed_day_start_active + ...
                minutes(hours(8) - (hours(params.ACTIVE_START_HOUR) + minutes(params.ACTIVE_START_MINUTE)));
            transformed_race_end_time = transformed_day_start_active + ...
                minutes(hours(17) - (hours(params.ACTIVE_START_HOUR) + minutes(params.ACTIVE_START_MINUTE)));
            
            idx_race_time_segment = find(transformed_times >= transformed_race_start_time & ...
                                        transformed_times <= transformed_race_end_time);
            
            if ~isempty(idx_race_time_segment)
                race_time_batteries_segment = batteries(idx_race_time_segment);
                
                if length(race_time_batteries_segment) >= window_size
                    smoothed_segment = movmean(race_time_batteries_segment, window_size);
                else
                    smoothed_segment = race_time_batteries_segment;
                end
                
                smoothed_batteries(idx_race_time_segment) = smoothed_segment;
            end
            
            cumulative_duration_for_smoothing = cumulative_duration_for_smoothing + params.ACTIVE_PERIOD_DURATION_MINUTES;
        end
    end

    function setupPasteStyleAxes(ax, params)
        % paste.txtスタイル軸設定
        
        ylim(ax, [0, params.BATTERY_CAPACITY_WH * 1.05]);
        
        % X軸ティック設定
        x_ticks_plot = [];
        x_labels_plot = {};
        cumulative_tick_duration = 0;
        
        x_ticks_plot = [x_ticks_plot, 0];
        x_labels_plot = [x_labels_plot, '6:20'];
        
        for day_idx = 0:(params.RACE_DURATION_DAYS-1)
            % 主要時刻ティック
            t_mc_end = cumulative_tick_duration + ...
                minutes(hours(7) + minutes(50) - (hours(params.ACTIVE_START_HOUR) + minutes(params.ACTIVE_START_MINUTE)));
            t_race_start = cumulative_tick_duration + ...
                minutes(hours(8) - (hours(params.ACTIVE_START_HOUR) + minutes(params.ACTIVE_START_MINUTE)));
            t_race_end = cumulative_tick_duration + ...
                minutes(hours(17) - (hours(params.ACTIVE_START_HOUR) + minutes(params.ACTIVE_START_MINUTE)));
            t_ec_end = cumulative_tick_duration + ...
                minutes(hours(params.ACTIVE_END_HOUR) + minutes(params.ACTIVE_END_MINUTE) - ...
                       (hours(params.ACTIVE_START_HOUR) + minutes(params.ACTIVE_START_MINUTE)));
            
            x_ticks_plot = [x_ticks_plot, t_mc_end, t_race_start, t_race_end, t_ec_end];
            x_labels_plot = [x_labels_plot, '7:50', '8:00', '17:00', '19:10'];
            
            if day_idx < params.RACE_DURATION_DAYS - 1
                t_next_day = cumulative_tick_duration + params.ACTIVE_PERIOD_DURATION_MINUTES;
                x_ticks_plot = [x_ticks_plot, t_next_day];
                x_labels_plot = [x_labels_plot, '6:20'];
            end
            
            cumulative_tick_duration = cumulative_tick_duration + params.ACTIVE_PERIOD_DURATION_MINUTES;
        end
        
        [x_ticks_plot, unique_idx] = unique(x_ticks_plot);
        x_labels_plot = x_labels_plot(unique_idx);
        
        xticks(ax, x_ticks_plot);
        xticklabels(ax, x_labels_plot);
        xtickangle(ax, 30);
        
        legend(ax, 'show', 'Location', 'southwest', 'FontSize', 10);
    end

%% ===============================
%  物理計算関数群
%% ===============================

    function dutyRatio = calculateDutyRatio(speed_kmh, fieldCore, battVoltage)
        % 簡易Duty比計算
        
        if speed_kmh <= 0 || isnan(speed_kmh)
            dutyRatio = 0;
            return;
        end
        
        % 簡易計算（実際の物理モデルは省略）
        base_duty = (speed_kmh / 100) * 60; % 60%を最大とする線形関係
        voltage_factor = 105 / battVoltage; % 基準電圧105Vからの補正
        field_factor = fieldCore / 4; % 界磁コア補正
        
        dutyRatio = base_duty * voltage_factor * field_factor;
        dutyRatio = max(0, min(95, dutyRatio));
    end

%% ===============================
%  paste.txtスタイル計算関数群
%% ===============================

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

    function closeSystem(~, ~)
        % システム終了
        if exist('t', 'var') && isvalid(t)
            stop(t);
            delete(t);
        end
        delete(handles.fig);
        fprintf('完全統合システム終了\n');
    end

end