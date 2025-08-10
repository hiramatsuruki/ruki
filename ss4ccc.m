%% ソーラーカー エネルギーマネジメント ツール（高精度物理モデル版）
%
% =========================================================================
% プログラムの設計思想:
% 1. モーター効率は95%で固定。
% 2. 消費電力は、走行抵抗と固定効率から計算される「モーター電力」と、
%    「補機電力(P_aux)」の和として定義される。
% 3. Duty比は、誘起電圧とコイル抵抗による電圧降下(I*R)を考慮した
%    物理モデルに基づき、バッテリー電圧の変更が正確に反映される。
% =========================================================================
%
% 実行手順:
%   1. このファイルをMATLABで実行する
%   2. GUIウィンドウが開く

function solarCarEnergyTool_FinalFidelity()
    % メイン関数：GUIのセットアップと起動
    
    % --- 変数の初期化 ---
    handles = struct();
    
    % 車両パラメータ
    vehicle = struct();
    vehicle.A = 0.8536;      % 前方投影面積 [m^2]
    vehicle.Cd = 0.09;    % 空気抵抗係数
    vehicle.mass = 210;   % 車両質量 [kg] 
    vehicle.fr = 0.003;   % 転がり抵抗係数
    vehicle.rho = 1.1075;   % 空気密度 [kg/m^3]
    vehicle.eta_inverter = 0.98; % インバーター効率
    vehicle.eta_motor = 0.95;    % モーター効率 (固定)
    vehicle.R_coil = 0.13;       % コイル抵抗 [Ω]
    vehicle.P_aux = 10;          % ★補機電力(制御系など) [W]★
    
    % 界磁コアの誘起電圧特性に関するデータ
    fieldCoreData = initializeFieldCoreData();
    
    % --- GUIの作成 ---
    createMainGUI();

    % =========================================================================
    %   ネスト関数（GUIの作成とコールバック）
    % =========================================================================
    
    function createMainGUI()
        handles.fig = figure('Name', 'ソーラーカー エネマネツール（高精度物理モデル版）', ...
                     'Position', [100, 100, 700, 600], ...
                     'Resize', 'off', 'MenuBar', 'none', 'NumberTitle', 'off');

        % (GUIコンポーネントの配置コード - 変更なし)
        uicontrol('Style', 'text', 'String', '速度-消費電力-Duty比-界磁コア 変換ツール', 'Position', [150, 550, 400, 30], 'FontSize', 14, 'FontWeight', 'bold');
        uicontrol('Style', 'text', 'String', '速度 [km/h]:', 'Position', [50, 500, 100, 20], 'HorizontalAlignment', 'left');
        handles.speedEdit = uicontrol('Style', 'edit', 'Position', [160, 500, 80, 25], 'Callback', @(s,e) updateFromSpeed());
        uicontrol('Style', 'text', 'String', '総消費電力 [W]:', 'Position', [50, 460, 100, 20], 'HorizontalAlignment', 'left');
        handles.powerEdit = uicontrol('Style', 'edit', 'Position', [160, 460, 80, 25], 'Callback', @(s,e) updateFromPower());
        uicontrol('Style', 'text', 'String', 'Duty比 [%]:', 'Position', [50, 420, 100, 20], 'HorizontalAlignment', 'left');
        handles.dutyEdit = uicontrol('Style', 'edit', 'Position', [160, 420, 80, 25], 'Callback', @(s,e) updateFromDuty());
        uicontrol('Style', 'text', 'String', '界磁コア [1-7]:', 'Position', [50, 380, 100, 20], 'HorizontalAlignment', 'left');
        handles.fieldCoreEdit = uicontrol('Style', 'edit', 'Position', [160, 380, 80, 25], 'String', '3', 'Callback', @(s,e) updateFromAny());
        uicontrol('Style', 'text', 'String', '勾配 [%]:', 'Position', [300, 500, 80, 20], 'HorizontalAlignment', 'left');
        handles.gradientEdit = uicontrol('Style', 'edit', 'Position', [390, 500, 60, 25], 'String', '0', 'Callback', @(s,e) updateFromAny());
        uicontrol('Style', 'text', 'String', '向かい風 [km/h]:', 'Position', [300, 460, 100, 20], 'HorizontalAlignment', 'left');
        handles.windEdit = uicontrol('Style', 'edit', 'Position', [410, 460, 60, 25], 'String', '0', 'Callback', @(s,e) updateFromAny());
        uicontrol('Style', 'text', 'String', 'バッテリー電圧 [V]:', 'Position', [300, 420, 120, 20], 'HorizontalAlignment', 'left');
        handles.voltageEdit = uicontrol('Style', 'edit', 'Position', [430, 420, 60, 25], 'String', '105', 'Callback', @(s,e) updateFromAny());
        uicontrol('Style', 'text', 'String', 'モーター効率:', 'Position', [300, 380, 100, 20], 'HorizontalAlignment', 'left');
        uicontrol('Style', 'text', 'String', '95.0%', 'Position', [410, 380, 60, 20], 'BackgroundColor', [0.9, 0.9, 0.9], 'FontWeight', 'bold');
        uicontrol('Style', 'text', 'String', '計算結果:', 'Position', [50, 330, 100, 20], 'FontSize', 12, 'FontWeight', 'bold');
        handles.resultText = uicontrol('Style', 'text', 'String', '値を入力してください', 'Position', [50, 230, 600, 90], 'HorizontalAlignment', 'left', 'BackgroundColor', [0.95, 0.95, 0.95]);
        uicontrol('Style', 'pushbutton', 'String', '消費 vs 速度', 'Position', [50, 170, 120, 35], 'Callback', @(s,e) plotPowerVsSpeed());
        uicontrol('Style', 'pushbutton', 'String', 'Duty vs 速度', 'Position', [180, 170, 120, 35], 'Callback', @(s,e) plotDutyVsSpeed());
        uicontrol('Style', 'pushbutton', 'String', 'クリア', 'Position', [310, 170, 80, 35], 'Callback', @(s,e) clearAll());
        uicontrol('Style', 'pushbutton', 'String', '終了', 'Position', [400, 170, 80, 35], 'Callback', @(s,e) close(handles.fig));
    end

    function updateFromAny()
        % 環境パラメータが変更されたら、速度が入力されていれば再計算
        speed_str = get(handles.speedEdit, 'String');
        if ~isempty(speed_str)
            updateFromSpeed();
        end
    end

    function updateFromSpeed()
        try
            speed_kmh = str2double(get(handles.speedEdit, 'String'));
            if isnan(speed_kmh) || speed_kmh < 0, error('速度を正しく入力してください'); end
            
            [gradient, wind, voltage, fieldCore] = getEnvironmentalParams();
            
            power_W = calculateTotalPowerFromSpeed(speed_kmh, vehicle, gradient, wind);
            duty_ratio = calculateDutyFromSpeed(speed_kmh, vehicle, voltage, gradient, wind, fieldCore, fieldCoreData);
            
            set(handles.powerEdit, 'String', sprintf('%.1f', power_W));
            set(handles.dutyEdit, 'String', sprintf('%.1f', duty_ratio));
            updateResultDisplay(speed_kmh, power_W, duty_ratio, fieldCore);
        catch ME
            set(handles.resultText, 'String', ['エラー: ', ME.message]);
        end
    end
    
    function updateFromPower()
        try
            power_W = str2double(get(handles.powerEdit, 'String'));
            if isnan(power_W) || power_W < vehicle.P_aux, error('総消費電力は補機電力以上にしてください'); end
            
            [gradient, wind, voltage, fieldCore] = getEnvironmentalParams();
            
            speed_kmh = calculateSpeedFromTotalPower(power_W, vehicle, gradient, wind);
            duty_ratio = calculateDutyFromSpeed(speed_kmh, vehicle, voltage, gradient, wind, fieldCore, fieldCoreData);
            
            set(handles.speedEdit, 'String', sprintf('%.1f', speed_kmh));
            set(handles.dutyEdit, 'String', sprintf('%.1f', duty_ratio));
            updateResultDisplay(speed_kmh, power_W, duty_ratio, fieldCore);
        catch ME
            set(handles.resultText, 'String', ['エラー: ', ME.message]);
        end
    end
    
    function updateFromDuty()
        try
            duty_ratio = str2double(get(handles.dutyEdit, 'String'));
            if isnan(duty_ratio) || duty_ratio < 0 || duty_ratio > 95, error('Duty比は0-95%で入力してください'); end
            
            [gradient, wind, voltage, fieldCore] = getEnvironmentalParams();
            
            speed_kmh = calculateSpeedFromDuty(duty_ratio, vehicle, voltage, gradient, wind, fieldCore, fieldCoreData);
            power_W = calculateTotalPowerFromSpeed(speed_kmh, vehicle, gradient, wind);
            
            set(handles.speedEdit, 'String', sprintf('%.1f', speed_kmh));
            set(handles.powerEdit, 'String', sprintf('%.1f', power_W));
            updateResultDisplay(speed_kmh, power_W, duty_ratio, fieldCore);
        catch ME
            set(handles.resultText, 'String', ['エラー: ', ME.message]);
        end
    end
    
    function [gradient, wind, voltage, fieldCore] = getEnvironmentalParams()
        gradient = str2double(get(handles.gradientEdit, 'String'));
        wind = str2double(get(handles.windEdit, 'String'));
        voltage = str2double(get(handles.voltageEdit, 'String'));
        fieldCore = round(str2double(get(handles.fieldCoreEdit, 'String')));
        if isnan(gradient), gradient = 0; end
        if isnan(wind), wind = 0; end
        if isnan(voltage), voltage = 105; end
        if isnan(fieldCore) || fieldCore < 1 || fieldCore > 7, fieldCore = 3; end
    end
    
    function updateResultDisplay(speed, power, duty, fieldCore)
        resultStr = sprintf(['計算結果:\n' ...
                            '・速度: %.1f km/h\n' ...
                            '・総消費電力: %.1f W\n' ...
                            '・Duty比: %.1f %%\n' ...
                            '・界磁コア: %d'], ...
                            speed, power, duty, fieldCore);
        set(handles.resultText, 'String', resultStr);
    end
    
    function plotPowerVsSpeed()
        [gradient, wind, ~, ~] = getEnvironmentalParams();
        speed_range = 0:2:120;
        power_range = arrayfun(@(s) calculateTotalPowerFromSpeed(s, vehicle, gradient, wind), speed_range);
        figure('Name', '総消費電力 vs 速度', 'Position', [200, 200, 700, 500]);
        plot(speed_range, power_range, 'b-', 'LineWidth', 2);
        xlabel('速度 [km/h]'); ylabel('総消費電力 [W]');
        title(sprintf('総消費電力 vs 速度 (勾配: %.1f%%, 風: %.1f km/h)', gradient, wind));
        grid on;
    end
    
    function plotDutyVsSpeed()
        [gradient, wind, voltage, currentFieldCore] = getEnvironmentalParams();
        speed_range = 0:2:120;
        duty_range = arrayfun(@(s) calculateDutyFromSpeed(s, vehicle, voltage, gradient, wind, currentFieldCore, fieldCoreData), speed_range);
        figure('Name', 'Duty比 vs 速度', 'Position', [250, 250, 700, 500]);
        plot(speed_range, duty_range, 'r-', 'LineWidth', 2, 'DisplayName', sprintf('界磁コア %d', currentFieldCore));
        xlabel('速度 [km/h]'); ylabel('Duty比 [%]');
        title(sprintf('Duty比 vs 速度 (界磁コア: %d, 電圧: %.0f V)', currentFieldCore, voltage));
        legend('show', 'Location', 'northwest'); grid on;
    end
    
    function clearAll()
        set(handles.speedEdit, 'String', '');
        set(handles.powerEdit, 'String', '');
        set(handles.dutyEdit, 'String', '');
        set(handles.fieldCoreEdit, 'String', '3');
        set(handles.resultText, 'String', 'クリアしました');
    end

    % =========================================================================
    %   ネスト関数（計算ロジック）
    % =========================================================================

    function fieldCoreData = initializeFieldCoreData()
        fieldCoreData.positions = linspace(0, 20*6/7, 7);
        fieldCoreData.reference_positions = [0, 20*2/7, 20*5/7];
        speed_range = 10:10:120;
        voltage_pos1 = 0.8 * speed_range + 5;
        voltage_pos3 = 0.9 * speed_range + 3;
        voltage_pos6 = 1.0 * speed_range + 2;
        fieldCoreData.coeff_pos1 = polyfit(speed_range, voltage_pos1, 2);
        fieldCoreData.coeff_pos3 = polyfit(speed_range, voltage_pos3, 2);
        fieldCoreData.coeff_pos6 = polyfit(speed_range, voltage_pos6, 2);
    end

    function V_ind = calculateInducedVoltage(speed_kmh, fieldCore, fcd)
        if speed_kmh <= 0, V_ind = 0; return; end
        position = fcd.positions(fieldCore);
        p_ref = [fcd.coeff_pos1; fcd.coeff_pos3; fcd.coeff_pos6];
        p_interp = interp1(fcd.reference_positions, p_ref, position, 'linear', 'extrap');
        V_ind = polyval(p_interp, speed_kmh);
        V_ind = max(0, V_ind);
    end

    function P_motor = calculateMotorPower(speed_kmh, veh, grad_pct, wind_kmh)
        if speed_kmh <= 0, P_motor = 0; return; end
        g = 9.81;
        speed_ms = speed_kmh / 3.6;
        effective_wind_ms = speed_ms + (wind_kmh / 3.6);
        grad_rad = atan(grad_pct / 100);
        F_air = 0.5 * veh.rho * veh.Cd * veh.A * effective_wind_ms^2;
        F_rolling = veh.fr * veh.mass * g * cos(grad_rad);
        F_gradient = veh.mass * g * sin(grad_rad);
        F_total = max(0, F_air + F_rolling + F_gradient);
        P_mech = F_total * speed_ms;
        P_motor = P_mech / (veh.eta_motor * veh.eta_inverter);
    end

    function P_total = calculateTotalPowerFromSpeed(speed_kmh, veh, grad_pct, wind_kmh)
        P_motor = calculateMotorPower(speed_kmh, veh, grad_pct, wind_kmh);
        P_total = P_motor + veh.P_aux;
    end

    function speed_kmh = calculateSpeedFromTotalPower(P_total, veh, grad_pct, wind_kmh)
        P_motor_target = P_total - veh.P_aux;
        if P_motor_target < 0, speed_kmh = 0; return; end
        f = @(s) calculateMotorPower(s, veh, grad_pct, wind_kmh) - P_motor_target;
        try, speed_kmh = fzero(f, 60); catch, speed_kmh = 0; end
        speed_kmh = max(0, speed_kmh);
    end

    function duty = calculateDutyFromSpeed(speed_kmh, veh, v_batt, grad_pct, wind_kmh, fc, fcd)
        if speed_kmh <= 0, duty = 0; return; end
        P_motor = calculateMotorPower(speed_kmh, veh, grad_pct, wind_kmh);
        V_ind = calculateInducedVoltage(speed_kmh, fc, fcd);
        R = veh.R_coil;
        
        % P_motor = V_ind*I + I^2*R  => R*I^2 + V_ind*I - P_motor = 0
        delta = V_ind^2 + 4 * R * P_motor;
        if delta < 0, I_phase = 0; else, I_phase = (-V_ind + sqrt(delta)) / (2 * R); end
        
        V_apply = V_ind + I_phase * R;
        duty = 100 * V_apply / v_batt;
        duty = max(0, min(95, duty));
    end

    function speed_kmh = calculateSpeedFromDuty(duty, veh, v_batt, grad_pct, wind_kmh, fc, fcd)
        if duty <= 0, speed_kmh = 0; return; end
        V_apply_target = v_batt * duty / 100;
        
        function error = objective_func(s)
            if s <= 0, V_apply_calc = 0;
            else
                P_motor = calculateMotorPower(s, veh, grad_pct, wind_kmh);
                V_ind = calculateInducedVoltage(s, fc, fcd);
                R = veh.R_coil;
                delta = V_ind^2 + 4 * R * P_motor;
                if delta < 0, I_phase = 0; else, I_phase = (-V_ind + sqrt(delta)) / (2 * R); end
                V_apply_calc = V_ind + I_phase * R;
            end
            error = V_apply_calc - V_apply_target;
        end
        
        try, speed_kmh = fzero(@objective_func, 60); catch, speed_kmh = 0; end
        speed_kmh = max(0, speed_kmh);
    end

end