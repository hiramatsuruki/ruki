%% ソーラーカー エネルギーマネジメント 速度-消費-Duty変換ツール
%
% 概要:
%   速度[km/h]、消費電力[W]、Duty比[%]の相互変換を行うGUIツール
%   勾配[%]と向かい風[km/h]を考慮した高精度計算
%
% 依存ライブラリ: 
%   - MATLAB基本機能のみ（特別なツールボックス不要）
%
% 実行手順:
%   1. このファイルを実行
%   2. GUIウィンドウが開く
%   3. 任意の値（速度/消費/Duty）を入力
%   4. 他の2つの値が自動計算される
%   5. グラフボタンでプロット表示
%
% 入力仕様:
%   - 速度: 10-120 km/h
%   - 消費電力: 100-3000 W  
%   - Duty比: 10-100%
%   - 勾配: -10 to +10%
%   - 向かい風: -30 to +30 km/h

function solarCarEnergyTool()
    % メイン関数：GUIを起動
    createMainGUI();
end

function createMainGUI()
    % GUIウィンドウの作成
    fig = figure('Name', 'ソーラーカー エネマネツール', ...
                 'Position', [100, 100, 600, 500], ...
                 'Resize', 'off', ...
                 'MenuBar', 'none', ...
                 'NumberTitle', 'off');
    
    % 車両パラメータ（ナレッジベースより）
    vehicle = struct();
    vehicle.A = 1.2;      % 前方投影面積 [m^2]
    vehicle.Cd = 0.09;    % 空気抵抗係数
    vehicle.mass = 210;   % 車両質量 [kg] 
    vehicle.fr = 0.003;   % 転がり抵抗係数
    vehicle.rho = 1.11;   % 空気密度 [kg/m^3]
    vehicle.eta_motor = 0.95;     % モーター効率
    vehicle.eta_inverter = 0.98;  % インバーター効率
    
    % GUI要素の配置
    % タイトル
    uicontrol('Style', 'text', 'String', '速度-消費電力-Duty比 変換ツール', ...
              'Position', [150, 450, 300, 30], 'FontSize', 14, 'FontWeight', 'bold');
    
    % === 入力フィールド群 ===
    % 速度入力
    uicontrol('Style', 'text', 'String', '速度 [km/h]:', ...
              'Position', [50, 400, 100, 20], 'HorizontalAlignment', 'left');
    speedEdit = uicontrol('Style', 'edit', 'Position', [160, 400, 80, 25], ...
                          'Callback', @(src,evt) updateFromSpeed());
    
    % 消費電力入力  
    uicontrol('Style', 'text', 'String', '消費電力 [W]:', ...
              'Position', [50, 360, 100, 20], 'HorizontalAlignment', 'left');
    powerEdit = uicontrol('Style', 'edit', 'Position', [160, 360, 80, 25], ...
                          'Callback', @(src,evt) updateFromPower());
    
    % Duty比入力
    uicontrol('Style', 'text', 'String', 'Duty比 [%]:', ...
              'Position', [50, 320, 100, 20], 'HorizontalAlignment', 'left');
    dutyEdit = uicontrol('Style', 'edit', 'Position', [160, 320, 80, 25], ...
                         'Callback', @(src,evt) updateFromDuty());
    
    % === 環境パラメータ ===
    % 勾配入力
    uicontrol('Style', 'text', 'String', '勾配 [%]:', ...
              'Position', [300, 400, 80, 20], 'HorizontalAlignment', 'left');
    gradientEdit = uicontrol('Style', 'edit', 'Position', [390, 400, 60, 25], ...
                             'String', '0');
    
    % 向かい風入力
    uicontrol('Style', 'text', 'String', '向かい風 [km/h]:', ...
              'Position', [300, 360, 100, 20], 'HorizontalAlignment', 'left');
    windEdit = uicontrol('Style', 'edit', 'Position', [410, 360, 60, 25], ...
                         'String', '0');
    
    % バッテリー電圧入力
    uicontrol('Style', 'text', 'String', 'バッテリー電圧 [V]:', ...
              'Position', [300, 320, 120, 20], 'HorizontalAlignment', 'left');
    voltageEdit = uicontrol('Style', 'edit', 'Position', [430, 320, 60, 25], ...
                            'String', '105');
    
    % === 結果表示エリア ===
    uicontrol('Style', 'text', 'String', '計算結果:', ...
              'Position', [50, 270, 100, 20], 'FontSize', 12, 'FontWeight', 'bold');
    
    resultText = uicontrol('Style', 'text', 'String', '値を入力してください', ...
                           'Position', [50, 180, 500, 80], ...
                           'HorizontalAlignment', 'left', ...
                           'BackgroundColor', [0.95, 0.95, 0.95]);
    
    % === ボタン群 ===
    uicontrol('Style', 'pushbutton', 'String', '消費 vs 速度グラフ', ...
              'Position', [50, 120, 140, 35], ...
              'Callback', @(src,evt) plotPowerVsSpeed());
    
    uicontrol('Style', 'pushbutton', 'String', '速度 vs Dutyグラフ', ...
              'Position', [210, 120, 140, 35], ...
              'Callback', @(src,evt) plotSpeedVsDuty());
    
    uicontrol('Style', 'pushbutton', 'String', 'クリア', ...
              'Position', [370, 120, 80, 35], ...
              'Callback', @(src,evt) clearAll());
    
    uicontrol('Style', 'pushbutton', 'String', '終了', ...
              'Position', [470, 120, 80, 35], ...
              'Callback', @(src,evt) close(fig));
    
    % === コールバック関数群 ===
    function updateFromSpeed()
        try
            speed_kmh = str2double(get(speedEdit, 'String'));
            if isnan(speed_kmh) || speed_kmh < 10 || speed_kmh > 120
                set(resultText, 'String', 'エラー: 速度は10-120 km/hで入力してください');
                return;
            end
            
            gradient = str2double(get(gradientEdit, 'String'));
            wind = str2double(get(windEdit, 'String'));
            voltage = str2double(get(voltageEdit, 'String'));
            
            % 速度から消費電力を計算
            power_W = calculatePowerFromSpeed(speed_kmh, vehicle, voltage, gradient, wind);
            
            % 速度からDuty比を計算
            duty_ratio = calculateDutyFromSpeed(speed_kmh, voltage);
            
            % 結果表示
            set(powerEdit, 'String', sprintf('%.1f', power_W));
            set(dutyEdit, 'String', sprintf('%.1f', duty_ratio));
            
            updateResultDisplay(speed_kmh, power_W, duty_ratio);
            
        catch ME
            set(resultText, 'String', ['計算エラー: ', ME.message]);
        end
    end
    
    function updateFromPower()
        try
            power_W = str2double(get(powerEdit, 'String'));
            if isnan(power_W) || power_W < 100 || power_W > 3000
                set(resultText, 'String', 'エラー: 消費電力は100-3000 Wで入力してください');
                return;
            end
            
            gradient = str2double(get(gradientEdit, 'String'));
            wind = str2double(get(windEdit, 'String'));
            voltage = str2double(get(voltageEdit, 'String'));
            
            % 消費電力から速度を計算（反復計算）
            speed_kmh = calculateSpeedFromPower(power_W, vehicle, voltage, gradient, wind);
            
            % 速度からDuty比を計算
            duty_ratio = calculateDutyFromSpeed(speed_kmh, voltage);
            
            % 結果表示
            set(speedEdit, 'String', sprintf('%.1f', speed_kmh));
            set(dutyEdit, 'String', sprintf('%.1f', duty_ratio));
            
            updateResultDisplay(speed_kmh, power_W, duty_ratio);
            
        catch ME
            set(resultText, 'String', ['計算エラー: ', ME.message]);
        end
    end
    
    function updateFromDuty()
        try
            duty_ratio = str2double(get(dutyEdit, 'String'));
            if isnan(duty_ratio) || duty_ratio < 10 || duty_ratio > 100
                set(resultText, 'String', 'エラー: Duty比は10-100%で入力してください');
                return;
            end
            
            gradient = str2double(get(gradientEdit, 'String'));
            wind = str2double(get(windEdit, 'String'));
            voltage = str2double(get(voltageEdit, 'String'));
            
            % Duty比から速度を計算
            speed_kmh = calculateSpeedFromDuty(duty_ratio, voltage);
            
            % 速度から消費電力を計算
            power_W = calculatePowerFromSpeed(speed_kmh, vehicle, voltage, gradient, wind);
            
            % 結果表示
            set(speedEdit, 'String', sprintf('%.1f', speed_kmh));
            set(powerEdit, 'String', sprintf('%.1f', power_W));
            
            updateResultDisplay(speed_kmh, power_W, duty_ratio);
            
        catch ME
            set(resultText, 'String', ['計算エラー: ', ME.message]);
        end
    end
    
    function updateResultDisplay(speed, power, duty)
        % 結果をわかりやすく表示
        resultStr = sprintf(['計算結果:\n' ...
                            '・速度: %.1f km/h\n' ...
                            '・消費電力: %.1f W\n' ...
                            '・Duty比: %.1f %%\n' ...
                            '・時間当り消費: %.1f Wh/h'], ...
                            speed, power, duty, power);
        set(resultText, 'String', resultStr);
    end
    
    function plotPowerVsSpeed()
        % 消費電力 vs 速度のグラフを作成
        gradient = str2double(get(gradientEdit, 'String'));
        wind = str2double(get(windEdit, 'String'));
        voltage = str2double(get(voltageEdit, 'String'));
        
        speed_range = 20:2:120;  % 20-120 km/h、2km/h刻み
        power_range = zeros(size(speed_range));
        
        for i = 1:length(speed_range)
            power_range(i) = calculatePowerFromSpeed(speed_range(i), vehicle, voltage, gradient, wind);
        end
        
        figure('Name', '消費電力 vs 速度', 'Position', [200, 200, 600, 400]);
        plot(speed_range, power_range, 'b-', 'LineWidth', 2);
        xlabel('速度 [km/h]', 'FontSize', 12);
        ylabel('消費電力 [W]', 'FontSize', 12);
        title(sprintf('消費電力 vs 速度 (勾配: %.1f%%, 風: %.1f km/h)', gradient, wind), 'FontSize', 14);
        grid on;
        
        % 現在の設定値をプロット
        current_speed = str2double(get(speedEdit, 'String'));
        current_power = str2double(get(powerEdit, 'String'));
        if ~isnan(current_speed) && ~isnan(current_power)
            hold on;
            plot(current_speed, current_power, 'ro', 'MarkerSize', 8, 'MarkerFaceColor', 'r');
            legend('特性曲線', '現在値', 'Location', 'northwest');
        end
    end
    
    function plotSpeedVsDuty()
        % 速度 vs Duty比のグラフを作成
        voltage = str2double(get(voltageEdit, 'String'));
        
        duty_range = 10:2:100;  % 10-100%、2%刻み
        speed_range = zeros(size(duty_range));
        
        for i = 1:length(duty_range)
            speed_range(i) = calculateSpeedFromDuty(duty_range(i), voltage);
        end
        
        figure('Name', '速度 vs Duty比', 'Position', [250, 250, 600, 400]);
        plot(duty_range, speed_range, 'g-', 'LineWidth', 2);
        xlabel('Duty比 [%]', 'FontSize', 12);
        ylabel('速度 [km/h]', 'FontSize', 12);
        title(sprintf('速度 vs Duty比 (バッテリー電圧: %.0f V)', voltage), 'FontSize', 14);
        grid on;
        
        % 現在の設定値をプロット
        current_duty = str2double(get(dutyEdit, 'String'));
        current_speed = str2double(get(speedEdit, 'String'));
        if ~isnan(current_duty) && ~isnan(current_speed)
            hold on;
            plot(current_duty, current_speed, 'ro', 'MarkerSize', 8, 'MarkerFaceColor', 'r');
            legend('特性曲線', '現在値', 'Location', 'northwest');
        end
    end
    
    function clearAll()
        % 全入力フィールドをクリア
        set(speedEdit, 'String', '');
        set(powerEdit, 'String', '');
        set(dutyEdit, 'String', '');
        set(resultText, 'String', 'クリアしました');
    end
end

%% ========== 計算関数群 ==========

function power_W = calculatePowerFromSpeed(speed_kmh, vehicle, voltage, gradient_percent, wind_kmh)
    % 速度から消費電力を計算
    % 参考: Cruise_resistance.m の走行抵抗計算ロジック
    
    g = 9.81;  % 重力加速度
    speed_ms = speed_kmh / 3.6;  % m/s変換
    
    % 向かい風考慮
    effective_wind_ms = speed_ms + (wind_kmh / 3.6);
    
    % 勾配考慮（sinθ ≈ θ近似、エネマネ理論より）
    gradient_rad = atan(gradient_percent / 100);
    
    % 各抵抗成分の計算
    F_air = 0.5 * vehicle.rho * vehicle.Cd * vehicle.A * effective_wind_ms^2;
    F_rolling = vehicle.fr * vehicle.mass * g * cos(gradient_rad);
    F_gradient = vehicle.mass * g * sin(gradient_rad);  % 勾配抵抗（mg×sinθ）
    
    F_total = max(0, F_air + F_rolling + F_gradient);
    
    % 機械的パワー
    power_mechanical = F_total * speed_ms;
    
    % 電気的消費電力（効率考慮）
    power_electrical = power_mechanical / (vehicle.eta_motor * vehicle.eta_inverter);
    
    % 電圧低下によるロス補正
    voltage_factor = 1 + (105 - voltage) * 0.02;  % 105Vを基準に補正
    power_W = max(0, power_electrical * voltage_factor);
end

function speed_kmh = calculateSpeedFromPower(target_power, vehicle, voltage, gradient_percent, wind_kmh)
    % 消費電力から速度を逆算（ニュートン法による反復計算）
    
    speed_guess = 60;  % 初期推定値 [km/h]
    tolerance = 0.1;   % 収束判定値
    max_iterations = 50;
    
    for iter = 1:max_iterations
        current_power = calculatePowerFromSpeed(speed_guess, vehicle, voltage, gradient_percent, wind_kmh);
        error = current_power - target_power;
        
        if abs(error) < tolerance
            break;
        end
        
        % 微分近似による補正
        delta_speed = 0.1;
        power_plus = calculatePowerFromSpeed(speed_guess + delta_speed, vehicle, voltage, gradient_percent, wind_kmh);
        gradient_approx = (power_plus - current_power) / delta_speed;
        
        if abs(gradient_approx) > 1e-6
            speed_guess = speed_guess - error / gradient_approx;
        else
            speed_guess = speed_guess * 0.9;  % 微小補正
        end
        
        % 範囲制限
        speed_guess = max(10, min(120, speed_guess));
    end
    
    speed_kmh = speed_guess;
end

function duty_ratio = calculateDutyFromSpeed(speed_kmh, voltage)
    % 速度からDuty比を計算
    % 参考: 速度から誘起電圧.xlsx のロジック
    
    max_speed_kmh = 120;    % 最大速度
    max_voltage = 108.75;   % 最大電圧時の基準
    
    % 線形近似によるDuty比計算
    duty_ratio = 100 * (speed_kmh / max_speed_kmh) * (max_voltage / voltage);
    
    % 範囲制限
    duty_ratio = max(10, min(100, duty_ratio));
end

function speed_kmh = calculateSpeedFromDuty(duty_ratio, voltage)
    % Duty比から速度を計算
    
    max_speed_kmh = 120;
    max_voltage = 108.75;
    
    % 逆変換
    speed_kmh = max_speed_kmh * (duty_ratio / 100) * (voltage / max_voltage);
    
    % 範囲制限
    speed_kmh = max(10, min(120, speed_kmh));
end

%% ========== メイン実行 ==========
% このファイルを実行すると自動的にGUIが起動します
solarCarEnergyTool();