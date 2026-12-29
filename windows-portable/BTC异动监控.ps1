# ============================================================
#  BTC 异动监控（便携版）
#  欧易 BTC 永续异动 -> 桌面置顶弹窗 + 提示音
#  Windows 10 自带 PowerShell 即可运行，无需安装任何软件
#  双击「启动.bat」运行；右键状态条打开设置（显示模式/主题/弹窗/声音等）
#  状态条默认贴合任务栏显示（停在托盘「^」箭头左侧，不压图标），也可切回桌面悬浮
# ============================================================

# ---------------- 配置区（改阈值就改这里，保存后重启生效） ----------------
$script:Cfg = @{
    PriceMove1mPct    = 0.25    # 价格 1分钟涨跌幅 % 触发
    PriceMove5mPct    = 0.6     # 价格 5分钟涨跌幅 %
    PriceMove15mPct   = 1.0     # 价格 15分钟涨跌幅 %
    OiChange5mPct     = 0.6     # 持仓量 5分钟变化 %
    OiChange15mPct    = 1.2     # 持仓量 15分钟变化 %
    FundingWarnPct    = 0.03    # 资金费率绝对值 %/8小时 提醒
    FundingExtremePct = 0.07    # 资金费率绝对值 %/8小时 极端
    LiqSingleUsd      = 200000  # 单笔爆仓金额 美元
    Liq5mTotalUsd     = 2000000 # 5分钟累计爆仓金额 美元
    BigTradeUsd       = 300000  # 大单成交金额 美元
    Cvd5mBtc          = 40      # CVD 5分钟净买/净卖 枚
    Cvd15mBtc         = 80      # CVD 15分钟净买/净卖 枚
    BuyRatioHigh      = 65      # 主动买占比 % 高于此触发
    BuyRatioLow       = 35      # 主动买占比 % 低于此触发
    BuyRatioMinVol    = 30      # 主动买卖比统计的最小成交量 枚
    BookRatioHigh     = 2.5     # 订单簿买卖比高于此触发
    BookRatioLow      = 0.4     # 订单簿买卖比低于此触发
    PremiumPct        = 0.05    # 标记价溢价绝对值 %
    VolumeSpikeMult   = 2.5     # 成交量放大到均量几倍触发
    KeyLevels         = @(45000, 48000, 50000)  # 关键价位 美元
}
# 冷却秒数：同类异动在冷却内不重复弹窗
$script:CooldownSec = @{
    price = 300; oi = 600; funding = 3600; liquidation = 300; level = 1800
    big_trade = 180; cvd = 600; book = 600; premium = 1800; indicator = 1800
}
# ---------------- 配置区结束 ----------------

# ---------------- 用户设置（右键状态条修改，保存在同目录 config.json） ----------------
$script:SettingsPath = Join-Path $PSScriptRoot 'config.json'
$script:Settings = @{
    Theme        = 'dark'        # dark深空黑 / light浅色简约 / orange比特币橙 / cyan青色科技
    BarMode      = 'taskbar'     # taskbar贴合任务栏 / floating桌面悬浮
    BarReserve   = 340           # 任务栏右侧预留宽度px（托盘图标+^箭头+日期），状态条右边缘停在预留区左侧
    FlashSeconds = 4             # 异动时状态条闪烁秒数，0=不闪
    PopupCorner  = 'bottomRight' # 弹窗位置 bottomRight右下/bottomLeft左下/topRight右上/topLeft左上
    PopupOrder   = 'edge'        # edge最新贴屏幕边缘 / far最新靠里（旧的贴边）
    PopupMax     = 5             # 同时最多显示几条弹窗
    PopupSeconds = 8             # 弹窗停留秒数，0=常驻手动关闭
    SoundStyle   = 'classic'     # classic经典蜂鸣 / ding清脆叮咚 / alarm低沉警报 / mute静音
    PopupSize    = 'medium'      # small小 / medium中 / large大 / xlarge特大
    BarOpacity   = 0.96          # 状态条透明度
    Muted        = $false
    Paused       = $false
}
try {
    if (Test-Path $script:SettingsPath) {
        $loaded = Get-Content $script:SettingsPath -Raw -Encoding UTF8 | ConvertFrom-Json
        foreach ($k in @($script:Settings.Keys)) {
            if ($null -ne $loaded.$k) { $script:Settings[$k] = $loaded.$k }
        }
    }
} catch { }
# 校验取值，防 config.json 被改坏
if (@('dark','light','orange','cyan') -notcontains $script:Settings.Theme) { $script:Settings.Theme = 'dark' }
if (@('classic','ding','alarm','mute') -notcontains $script:Settings.SoundStyle) { $script:Settings.SoundStyle = 'classic' }
if (@('small','medium','large','xlarge') -notcontains $script:Settings.PopupSize) { $script:Settings.PopupSize = 'medium' }
if (@('taskbar','floating') -notcontains $script:Settings.BarMode) { $script:Settings.BarMode = 'taskbar' }
$script:Settings.BarReserve = [int]$script:Settings.BarReserve
if (@(220,340,460) -notcontains $script:Settings.BarReserve) { $script:Settings.BarReserve = 340 }
if (@('bottomRight','bottomLeft','topRight','topLeft') -notcontains $script:Settings.PopupCorner) { $script:Settings.PopupCorner = 'bottomRight' }
if (@('edge','far') -notcontains $script:Settings.PopupOrder) { $script:Settings.PopupOrder = 'edge' }
$script:Settings.FlashSeconds = [int]$script:Settings.FlashSeconds
if (@(0,2,4,8) -notcontains $script:Settings.FlashSeconds) { $script:Settings.FlashSeconds = 4 }
$script:Settings.PopupMax = [int]$script:Settings.PopupMax
if ($script:Settings.PopupMax -lt 1 -or $script:Settings.PopupMax -gt 12) { $script:Settings.PopupMax = 5 }
$script:Settings.PopupSeconds = [int]$script:Settings.PopupSeconds
if (@(0,3,5,8,12,20) -notcontains $script:Settings.PopupSeconds) { $script:Settings.PopupSeconds = 8 }
$script:Settings.BarOpacity = [double]$script:Settings.BarOpacity
if ($script:Settings.BarOpacity -lt 0.4 -or $script:Settings.BarOpacity -gt 1) { $script:Settings.BarOpacity = 0.96 }
function Save-Settings {
    try {
        $script:Settings | ConvertTo-Json | Set-Content -Path $script:SettingsPath -Encoding UTF8
    } catch { }
}

Add-Type -AssemblyName System.Windows.Forms
Add-Type -AssemblyName System.Drawing
[void][System.Net.WebSockets.ClientWebSocket]
[System.Windows.Forms.Application]::EnableVisualStyles()
[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12

# 单实例：已经在跑就不重复启动
$script:Mutex = New-Object System.Threading.Mutex($false, 'BTCMonitorPortableSingleInstance')
$gotMutex = $false
try { $gotMutex = $script:Mutex.WaitOne(0) } catch [System.Threading.AbandonedMutexException] { $gotMutex = $true }
if (-not $gotMutex) { exit }

# ---------------- 状态 ----------------
$script:Price = $null; $script:Open24 = $null
$script:Oi = $null; $script:Funding = $null
$script:Mark = $null; $script:IndexPx = $null
$script:BookRatio = $null; $script:BidUsd = $null; $script:AskUsd = $null
$script:Prices = New-Object System.Collections.ArrayList   # @(时间戳, 价格)
$script:Ois    = New-Object System.Collections.ArrayList   # @(时间戳, 持仓量枚)
$script:Trades = New-Object System.Collections.ArrayList   # @(时间戳, side, 枚)
$script:Liqs   = New-Object System.Collections.ArrayList   # @(时间戳, 多头爆仓/空头爆仓, 美元)
$script:LastAlert = @{}
$script:LevelSide = @{}
$script:PrevInd = @{}
$script:Muted = [bool]$script:Settings.Muted
$script:Paused = [bool]$script:Settings.Paused
$script:Connected = $false
$script:LastPriceStore = 0; $script:LastOiStore = 0
$script:LastCheck = @{}
$script:Popups = New-Object System.Collections.ArrayList
$script:AlertQueue = New-Object System.Collections.Queue
$script:Queue = New-Object 'System.Collections.Concurrent.ConcurrentQueue[string]'

function Now-Ts { return [DateTimeOffset]::UtcNow.ToUnixTimeMilliseconds() / 1000.0 }
function To-Double($v) {
    if ($null -eq $v) { return $null }
    return [double]::Parse([string]$v, [Globalization.CultureInfo]::InvariantCulture)
}
function Fmt-Num($v, $nd) {
    if ($null -eq $v) { return '-' }
    return $v.ToString('N' + $nd, [Globalization.CultureInfo]::InvariantCulture)
}
function Test-Cooldown($kind) {
    $now = Now-Ts
    $cd = $script:CooldownSec[$kind]
    if ($null -eq $cd) { $cd = 300 }
    if (-not $script:LastAlert.ContainsKey($kind) -or ($now - $script:LastAlert[$kind]) -ge $cd) {
        $script:LastAlert[$kind] = $now
        return $true
    }
    return $false
}
function Test-Throttle($key, $sec) {
    $now = Now-Ts
    if (-not $script:LastCheck.ContainsKey($key) -or ($now - $script:LastCheck[$key]) -ge $sec) {
        $script:LastCheck[$key] = $now
        return $true
    }
    return $false
}
function Prune-List($list, $keepSec) {
    $cut = (Now-Ts) - $keepSec
    $n = 0
    while ($n -lt $list.Count -and $list[$n][0] -lt $cut) { $n++ }
    if ($n -gt 0) { $list.RemoveRange(0, $n) }
}
function Get-Ago($list, $sec) {
    $target = (Now-Ts) - $sec
    for ($i = $list.Count - 1; $i -ge 0; $i--) {
        if ($list[$i][0] -le $target) { return $list[$i][1] }
    }
    return $null
}
function Get-ChgPct($list, $sec, $cur) {
    $old = Get-Ago $list $sec
    if ($null -eq $old -or $null -eq $cur -or $old -eq 0) { return $null }
    return ($cur - $old) / $old * 100
}
function Get-Cvd($sec) {
    $cut = (Now-Ts) - $sec
    $buy = 0.0; $sell = 0.0
    for ($i = $script:Trades.Count - 1; $i -ge 0; $i--) {
        $t = $script:Trades[$i]
        if ($t[0] -lt $cut) { break }
        if ($t[1] -eq 'buy') { $buy += $t[2] } else { $sell += $t[2] }
    }
    return @{ Net = ($buy - $sell); Buy = $buy; Sell = $sell }
}
function Get-Liq5m {
    $cut = (Now-Ts) - 300
    $long = 0.0; $short = 0.0
    for ($i = $script:Liqs.Count - 1; $i -ge 0; $i--) {
        $t = $script:Liqs[$i]
        if ($t[0] -lt $cut) { break }
        if ($t[1] -eq '多头爆仓') { $long += $t[2] } else { $short += $t[2] }
    }
    return @{ Long = $long; Short = $short }
}
function Get-OiRelation($sec, $label, $pchg) {
    # 同窗口量价关系：OI变化% + 四种组合定性
    $oi = Get-ChgPct $script:Ois $sec $script:Oi
    if ($null -eq $oi -or $null -eq $pchg) { return 'OI数据不足，量价关系待确认' }
    if ([math]::Abs($oi) -lt 0.1) { return ('OI {0}{1:+0.00;-0.00}%，基本没变，存量资金博弈' -f $label, $oi) }
    if ($pchg -gt 0 -and $oi -gt 0) { $combo = '价涨量增，新多进场' }
    elseif ($pchg -gt 0) { $combo = '价涨量减，空头回补' }
    elseif ($oi -gt 0) { $combo = '价跌量增，新空进场' }
    else { $combo = '价跌量减，多头平仓' }
    return ('OI {0}{1:+0.00;-0.00}%，{2}' -f $label, $oi, $combo)
}
function Get-FlowCause($sec = 300, $label = '5分钟', $pchg = $null) {
    # 量价关系打头，再结合订单流/爆仓
    if ($null -eq $pchg) { $pchg = Get-ChgPct $script:Prices $sec $script:Price }
    $parts = New-Object System.Collections.ArrayList
    [void]$parts.Add((Get-OiRelation $sec $label $pchg))
    $c5 = (Get-Cvd 300).Net
    $liq = Get-Liq5m
    if ($c5 -ge 15) { [void]$parts.Add(('主动买盘涌入，CVD 5分钟净买+{0:F0}枚' -f $c5)) }
    elseif ($c5 -le -15) { [void]$parts.Add(('主动卖盘涌入，CVD 5分钟净卖{0:F0}枚' -f $c5)) }
    if ($liq.Short -ge 100000) { [void]$parts.Add(('空头爆仓{0:F0}万美元助推' -f ($liq.Short / 10000))) }
    if ($liq.Long -ge 100000) { [void]$parts.Add(('多头爆仓{0:F0}万美元助推' -f ($liq.Long / 10000))) }
    $take = [math]::Min(3, $parts.Count)
    return ($parts[0..($take - 1)] -join '；')
}

# ---------------- 提示音 ----------------
function Play-AlertSound($dir, [switch]$Force) {
    if (-not $Force -and ($script:Muted -or $script:Settings.SoundStyle -eq 'mute')) { return }
    $style = $script:Settings.SoundStyle
    if ($style -eq 'mute') { $style = 'classic' }
    try {
        if ($style -eq 'ding') {
            # 清脆叮咚：高音、稍长
            if ($dir -eq 'up')        { [Console]::Beep(1568, 180); [Console]::Beep(2093, 260) }
            elseif ($dir -eq 'down')  { [Console]::Beep(1046, 200); [Console]::Beep(784, 300) }
            else                      { [Console]::Beep(1318, 240) }
        } elseif ($style -eq 'alarm') {
            # 低沉警报：三连音
            if ($dir -eq 'up')        { [Console]::Beep(740, 140); [Console]::Beep(880, 140); [Console]::Beep(1108, 200) }
            elseif ($dir -eq 'down')  { [Console]::Beep(587, 160); [Console]::Beep(494, 160); [Console]::Beep(392, 260) }
            else                      { [Console]::Beep(659, 180); [Console]::Beep(659, 180) }
        } else {
            # 经典蜂鸣
            if ($dir -eq 'up')        { [Console]::Beep(1180, 130); [Console]::Beep(1560, 160) }
            elseif ($dir -eq 'down')  { [Console]::Beep(620, 150); [Console]::Beep(440, 190) }
            else                      { [Console]::Beep(880, 180) }
        }
    } catch {
        try { [System.Media.SystemSounds]::Asterisk.Play() } catch { }
    }
}

# ---------------- 主题 ----------------
$script:Themes = @{
    dark = @{  # 深空黑
        Bg = @(13,20,32); Panel = @(17,27,43); Text = @(232,240,248); Muted = @(139,160,184)
        Accent = @(247,147,26); Price = @(255,255,255); Border = @(45,65,92)
        Up = @(0,235,120); Down = @(255,70,70); Warn = @(255,200,0)
    }
    light = @{  # 浅色简约
        Bg = @(245,247,250); Panel = @(255,255,255); Text = @(30,41,59); Muted = @(100,116,139)
        Accent = @(247,147,26); Price = @(15,23,42); Border = @(203,213,225)
        Up = @(0,160,60); Down = @(225,0,0); Warn = @(190,120,0)
    }
    orange = @{  # 比特币橙
        Bg = @(26,18,8); Panel = @(38,26,12); Text = @(255,243,224); Muted = @(196,164,124)
        Accent = @(247,147,26); Price = @(255,200,100); Border = @(92,62,28)
        Up = @(0,240,130); Down = @(255,85,85); Warn = @(255,215,0)
    }
    cyan = @{  # 青色科技
        Bg = @(4,24,32); Panel = @(6,36,48); Text = @(224,252,255); Muted = @(125,190,205)
        Accent = @(34,211,238); Price = @(235,253,255); Border = @(21,80,100)
        Up = @(0,240,160); Down = @(255,90,110); Warn = @(255,215,0)
    }
}
function Col-Of($rgb) { return [System.Drawing.Color]::FromArgb($rgb[0], $rgb[1], $rgb[2]) }
function Apply-Theme {
    $t = $script:Themes[$script:Settings.Theme]
    $script:ColBg = Col-Of $t.Bg;       $script:ColPanel = Col-Of $t.Panel
    $script:ColText = Col-Of $t.Text;   $script:ColMuted = Col-Of $t.Muted
    $script:ColAccent = Col-Of $t.Accent; $script:ColPrice = Col-Of $t.Price
    $script:ColBorder = Col-Of $t.Border
    $script:ColUp = Col-Of $t.Up; $script:ColDown = Col-Of $t.Down; $script:ColWarn = Col-Of $t.Warn
    # 状态条和菜单（已创建时）跟着换肤
    if ($null -ne $script:Bar) {
        $script:Bar.BackColor = $script:ColBg
        $script:Bar.Opacity = $script:Settings.BarOpacity
        $script:AccentLine.BackColor = $script:ColAccent
        $script:LblPrice.ForeColor = $script:ColPrice
        $script:Lbl24.ForeColor = $script:ColMuted
        $script:Menu.BackColor = $script:ColPanel
        $script:Menu.ForeColor = $script:ColText
    }
}
Apply-Theme

# ---------------- 弹窗 ----------------
function Get-PopupGeom {
    switch ($script:Settings.PopupSize) {
        'small' { return @{ W = 320; H = 100;  Title = 10; Body = 9;  Small = 8 } }
        'large'  { return @{ W = 444; H = 132; Title = 13; Body = 12; Small = 10 } }
        'xlarge' { return @{ W = 500; H = 168; Title = 20; Body = 17; Small = 14 } }
        default { return @{ W = 376; H = 110; Title = 11; Body = 10; Small = 9 } }
    }
}
function Get-StackPositions($extraW, $extraH) {
    # 按当前弹窗位置/新旧顺序算每条弹窗的目标坐标（与 $script:Popups 同序，extra 为即将新增的一条）
    $work = [System.Windows.Forms.Screen]::PrimaryScreen.WorkingArea
    $corner = $script:Settings.PopupCorner
    $isBottom = $corner.StartsWith('bottom')
    $isRight = $corner.EndsWith('Right')
    $items = New-Object System.Collections.ArrayList
    foreach ($p in $script:Popups) { [void]$items.Add(@{ W = $p.Width; H = $p.Height }) }
    if ($null -ne $extraW) { [void]$items.Add(@{ W = $extraW; H = $extraH }) }
    $positions = New-Object System.Collections.ArrayList
    for ($i = 0; $i -lt $items.Count; $i++) { [void]$positions.Add($null) }
    # 从屏幕边缘往里排的顺序：最新贴边=edge 时最新排第一，far 时最旧排第一
    $order = New-Object System.Collections.ArrayList
    if ($script:Settings.PopupOrder -eq 'edge') {
        for ($i = $items.Count - 1; $i -ge 0; $i--) { [void]$order.Add($i) }
    } else {
        for ($i = 0; $i -lt $items.Count; $i++) { [void]$order.Add($i) }
    }
    if ($isBottom) {
        $cursor = $work.Bottom - 16
        # 桌面悬浮模式下状态条在右下角，右下弹窗给它让位
        if ($corner -eq 'bottomRight' -and $script:Settings.BarMode -eq 'floating') { $cursor = $work.Bottom - 76 }
    } else {
        $cursor = $work.Top + 16
    }
    foreach ($idx in $order) {
        $it = $items[$idx]
        if ($isRight) { $x = $work.Right - $it.W - 16 } else { $x = $work.Left + 16 }
        if ($isBottom) { $y = $cursor - $it.H; $cursor = $y - 10 }
        else { $y = $cursor; $cursor = $y + $it.H + 10 }
        $positions[$idx] = @{ X = $x; Y = $y }
    }
    return ,$positions
}
function Move-Popups {
    $positions = Get-StackPositions $null $null
    for ($i = 0; $i -lt $script:Popups.Count; $i++) {
        $p = $script:Popups[$i]
        $p.Tag.TargetX = $positions[$i].X
        $p.Tag.TargetY = $positions[$i].Y
        # 越旧越淡：最新 97%，往旧每条减 12%，最低 55%
        $age = ($script:Popups.Count - 1) - $i
        $p.Tag.TargetOpacity = [math]::Max(0.55, 0.97 - 0.12 * $age)
    }
}
function Close-Popup($form, [switch]$NoFill) {
    if ($script:Popups.Contains($form)) { [void]$script:Popups.Remove($form) }
    try { $form.Tag.Timer.Stop(); $form.Tag.Timer.Dispose() } catch { }
    try { $form.Close(); $form.Dispose() } catch { }
    Move-Popups
    while (-not $NoFill -and $script:Popups.Count -lt $script:Settings.PopupMax -and $script:AlertQueue.Count -gt 0) {
        $next = $script:AlertQueue.Dequeue()
        New-Popup $next.Dir $next.Title $next.Core $next.Reason
    }
}
function New-Popup($dir, $title, $core, $reason) {
    $work = [System.Windows.Forms.Screen]::PrimaryScreen.WorkingArea
    $g = Get-PopupGeom
    if ($dir -eq 'up') { $accent = $script:ColUp; $arrow = '▲' }
    elseif ($dir -eq 'down') { $accent = $script:ColDown; $arrow = '▼' }
    else { $accent = $script:ColWarn; $arrow = '◆' }

    # 按文字实际长度测量高度：核心行和原因行自动换行，弹窗高度自动撑高，不截断（长原因可多行）
    $fontTitle = New-Object System.Drawing.Font('Microsoft YaHei UI', $g.Title, [System.Drawing.FontStyle]::Bold)
    $fontBody = New-Object System.Drawing.Font('Microsoft YaHei UI', $g.Body, [System.Drawing.FontStyle]::Bold)
    $fontSmall = New-Object System.Drawing.Font('Microsoft YaHei UI', $g.Small)
    $contentW = $g.W - 34
    $wrapFlags = [System.Windows.Forms.TextFormatFlags]::WordBreak
    $coreH = [System.Windows.Forms.TextRenderer]::MeasureText($core, $fontBody, (New-Object System.Drawing.Size($contentW, 10000)), $wrapFlags).Height
    $reasonText = "原因：$reason"
    $reasonH = [System.Windows.Forms.TextRenderer]::MeasureText($reasonText, $fontSmall, (New-Object System.Drawing.Size($contentW, 10000)), $wrapFlags).Height
    $titleH = [int][math]::Max(26, $g.Title * 2)
    $coreH = [int][math]::Max(($g.Body * 2), $coreH)
    $reasonH = [int][math]::Max(($g.Small * 2), $reasonH)
    $topPad = [int][math]::Max(10, $g.Title * 0.7)
    $coreY = $topPad + $titleH + 6
    $reasonY = $coreY + $coreH + 4
    $popupH = $reasonY + $reasonH + 12
    if ($popupH -lt $g.H) { $popupH = $g.H }

    # 先算好最终位置，创建时就定位 + 透明，Show 后再滑入，避免左上角闪一下
    $positions = Get-StackPositions $g.W $popupH
    $targetX = $positions[$positions.Count - 1].X
    $targetY = $positions[$positions.Count - 1].Y
    if ($script:Settings.PopupCorner.EndsWith('Right')) { $startX = $targetX + 56 } else { $startX = $targetX - 56 }

    $form = New-Object System.Windows.Forms.Form
    $form.FormBorderStyle = 'None'
    $form.ShowInTaskbar = $false
    $form.TopMost = $true
    $form.StartPosition = 'Manual'
    $form.BackColor = $script:ColPanel
    $form.Opacity = 0
    $form.Size = New-Object System.Drawing.Size($g.W, $popupH)
    $form.Location = New-Object System.Drawing.Point($startX, $targetY)
    $expire = 0
    if ($script:Settings.PopupSeconds -gt 0) { $expire = (Now-Ts) + $script:Settings.PopupSeconds }
    $form.Tag = @{ TargetX = $targetX; TargetY = $targetY; Sliding = $true; TargetOpacity = 0.97
                   ExpireAt = $expire; Timer = $null; BorderColor = $script:ColBorder }

    # 细边框（Paint 描边）
    $form.Add_Paint({
        param($sender, $e)
        $pen = New-Object System.Drawing.Pen($sender.Tag.BorderColor, 1)
        $e.Graphics.DrawRectangle($pen, 0, 0, ($sender.Width - 1), ($sender.Height - 1))
        $pen.Dispose()
    })

    $bar = New-Object System.Windows.Forms.Panel
    $bar.BackColor = $accent
    $bar.Location = New-Object System.Drawing.Point(0, 0)
    $bar.Size = New-Object System.Drawing.Size(8, $popupH)
    $form.Controls.Add($bar)

    $badge = New-Object System.Windows.Forms.Label
    $badge.Text = $arrow
    $badge.Font = $fontTitle
    $badge.ForeColor = [System.Drawing.Color]::White
    $badge.BackColor = $accent
    $badge.TextAlign = 'MiddleCenter'
    $badge.Location = New-Object System.Drawing.Point(18, $topPad)
    $badge.Size = New-Object System.Drawing.Size($titleH, $titleH)
    $form.Controls.Add($badge)

    # 时间标签宽度按实际文字测量（特大档字号大，固定宽度会把时间挤成两行）
    $fontTime = New-Object System.Drawing.Font('Consolas', $g.Small)
    $timeText = Get-Date -Format 'HH:mm:ss'
    $timeW = [System.Windows.Forms.TextRenderer]::MeasureText($timeText, $fontTime).Width + 6
    $timeX = $g.W - 16 - $timeW

    $lblTitle = New-Object System.Windows.Forms.Label
    $lblTitle.Text = $title
    $lblTitle.Font = $fontTitle
    $lblTitle.ForeColor = $accent
    $lblTitle.Location = New-Object System.Drawing.Point((26 + $titleH), ($topPad + 1))
    $lblTitle.Size = New-Object System.Drawing.Size(($timeX - 34 - $titleH), $titleH)
    $form.Controls.Add($lblTitle)

    $lblTime = New-Object System.Windows.Forms.Label
    $lblTime.Text = $timeText
    $lblTime.Font = $fontTime
    $lblTime.ForeColor = $script:ColMuted
    $lblTime.TextAlign = 'TopRight'
    $lblTime.AutoSize = $false
    $lblTime.Location = New-Object System.Drawing.Point($timeX, ($topPad + 3))
    $lblTime.Size = New-Object System.Drawing.Size($timeW, $titleH)
    $form.Controls.Add($lblTime)

    $lblCore = New-Object System.Windows.Forms.Label
    $lblCore.Text = $core
    $lblCore.Font = $fontBody
    $lblCore.ForeColor = $script:ColText
    $lblCore.Location = New-Object System.Drawing.Point(18, $coreY)
    $lblCore.Size = New-Object System.Drawing.Size($contentW, $coreH)
    $form.Controls.Add($lblCore)

    $lblReason = New-Object System.Windows.Forms.Label
    $lblReason.Text = $reasonText
    $lblReason.Font = $fontSmall
    $lblReason.ForeColor = $script:ColMuted
    $lblReason.Location = New-Object System.Drawing.Point(18, $reasonY)
    $lblReason.Size = New-Object System.Drawing.Size($contentW, $reasonH)
    $form.Controls.Add($lblReason)

    $clickClose = {
        $f = $this.FindForm()
        if ($null -eq $f) { $f = $this }
        Close-Popup $f
    }
    foreach ($ctl in @($form, $bar, $badge, $lblTitle, $lblTime, $lblCore, $lblReason)) {
        $ctl.Add_Click($clickClose)
    }

    $timer = New-Object System.Windows.Forms.Timer
    $timer.Interval = 16
    $form.Tag.Timer = $timer
    $timer.Add_Tick({
        param($sender, $e)
        $f = $sender.Tag
        # 平滑滑向目标位置（新弹窗滑入、旧弹窗让位/换角时一起动）
        foreach ($axis in @('Left', 'Top')) {
            if ($axis -eq 'Left') { $target = $f.Tag.TargetX } else { $target = $f.Tag.TargetY }
            $diff = $target - $f.$axis
            if ($diff -ne 0) {
                $step = [int][math]::Ceiling([math]::Abs($diff) / 5)
                if ($step -lt 8) { $step = 8 }
                if ([math]::Abs($diff) -le $step) { $f.$axis = $target }
                elseif ($diff -gt 0) { $f.$axis = $f.$axis + $step }
                else { $f.$axis = $f.$axis - $step }
            }
        }
        if ($f.Left -eq $f.Tag.TargetX -and $f.Top -eq $f.Tag.TargetY) { $f.Tag.Sliding = $false }
        # 透明度平滑过渡到目标值（新弹窗淡入、旧弹窗变淡）
        $odiff = $f.Tag.TargetOpacity - $f.Opacity
        if ([math]::Abs($odiff) -gt 0.01) {
            if ($odiff -gt 0) { $f.Opacity = [math]::Min($f.Tag.TargetOpacity, $f.Opacity + 0.05) }
            else { $f.Opacity = [math]::Max($f.Tag.TargetOpacity, $f.Opacity - 0.03) }
        }
        if ($f.Tag.ExpireAt -gt 0 -and (Now-Ts) -ge $f.Tag.ExpireAt) { Close-Popup $f }
    })
    $timer.Tag = $form

    [void]$script:Popups.Add($form)
    $form.Show()
    Move-Popups
    $timer.Start()
    Start-BarFlash $dir
    Play-AlertSound $dir
}
function Show-Alert($dir, $title, $core, $reason, [switch]$Force) {
    if ($script:Paused -and -not $Force) { return }
    if ($script:Settings.PopupSeconds -eq 0) {
        # 常驻模式:弹窗不自动消失,新弹窗进来超出条数上限时把最旧的强制挤出去,不排队等
        while ($script:Popups.Count -ge $script:Settings.PopupMax -and $script:Popups.Count -gt 0) {
            Close-Popup $script:Popups[0] -NoFill
        }
        New-Popup $dir $title $core $reason
        return
    }
    if ($script:Popups.Count -ge $script:Settings.PopupMax) {
        while ($script:AlertQueue.Count -ge 12) { [void]$script:AlertQueue.Dequeue() }
        $script:AlertQueue.Enqueue(@{ Dir = $dir; Title = $title; Core = $core; Reason = $reason })
        return
    }
    New-Popup $dir $title $core $reason
}

# ---------------- 异动检查 ----------------
function Check-Price {
    if ($null -eq $script:Price) { return }
    $rules = @(
        @{ Sec = 60;  Thr = $script:Cfg.PriceMove1mPct;  Label = '1分钟' },
        @{ Sec = 300; Thr = $script:Cfg.PriceMove5mPct;  Label = '5分钟' },
        @{ Sec = 900; Thr = $script:Cfg.PriceMove15mPct; Label = '15分钟' }
    )
    foreach ($r in $rules) {
        $c = Get-ChgPct $script:Prices $r.Sec $script:Price
        if ($null -ne $c -and [math]::Abs($c) -ge $r.Thr -and (Test-Cooldown 'price')) {
            $old = Get-Ago $script:Prices $r.Sec
            if ($c -gt 0) { $dir = 'up'; $word = '涨' } else { $dir = 'down'; $word = '跌' }
            Show-Alert $dir '价格异动' ('BTC {0}{1}{2:F2}%，{3}→{4}美元' -f $r.Label, $word, [math]::Abs($c), (Fmt-Num $old 0), (Fmt-Num $script:Price 0)) (Get-FlowCause $r.Sec $r.Label $c)
            return
        }
    }
}
function Check-Oi {
    if ($null -eq $script:Oi -or $null -eq $script:Price) { return }
    $rules = @(
        @{ Sec = 300; Thr = $script:Cfg.OiChange5mPct;  Label = '5分钟' },
        @{ Sec = 900; Thr = $script:Cfg.OiChange15mPct; Label = '15分钟' }
    )
    foreach ($r in $rules) {
        $c = Get-ChgPct $script:Ois $r.Sec $script:Oi
        $p = Get-ChgPct $script:Prices $r.Sec $script:Price
        if ($null -ne $c -and [math]::Abs($c) -ge $r.Thr -and (Test-Cooldown 'oi')) {
            if ($null -ne $p -and $p -gt 0 -and $c -gt 0) { $dir = 'up'; $combo = '价涨+持仓涨，新多进场' }
            elseif ($null -ne $p -and $p -gt 0) { $dir = 'up'; $combo = '价涨+持仓跌，空头回补（涨势燃料有限）' }
            elseif ($c -gt 0) { $dir = 'down'; $combo = '价跌+持仓涨，新空进场' }
            else { $dir = 'down'; $combo = '价跌+持仓跌，多头平仓离场' }
            if ($c -gt 0) { $word = '增' } else { $word = '减' }
            $pText = '-'
            if ($null -ne $p) { $pText = '{0:+0.00;-0.00}%' -f $p }
            Show-Alert $dir '持仓量异动' ('持仓量{0}{1}{2:F2}%至{3}枚，同期价格{4}' -f $r.Label, $word, [math]::Abs($c), (Fmt-Num $script:Oi 0), $pText) $combo
            return
        }
    }
}
function Check-Funding {
    if ($null -eq $script:Funding) { return }
    $pct = $script:Funding * 100
    if ([math]::Abs($pct) -ge $script:Cfg.FundingWarnPct -and (Test-Cooldown 'funding')) {
        if ([math]::Abs($pct) -ge $script:Cfg.FundingExtremePct) { $level = '极端' } else { $level = '偏高' }
        if ($pct -gt 0) { $reason = '多头拥挤在付费，防多头踩踏回落' }
        else { $reason = '空头拥挤在付费，防轧空反弹' }
        Show-Alert 'neutral' ('资金费率' + $level) ('费率{0:+0.0000;-0.0000}%/8小时，现价{1}美元' -f $pct, (Fmt-Num $script:Price 0)) $reason
    }
}
function Check-Levels {
    if ($null -eq $script:Price) { return }
    foreach ($lv in $script:Cfg.KeyLevels) {
        if ($script:Price -ge $lv) { $side = 'above' } else { $side = 'below' }
        $prev = $script:LevelSide[$lv]
        $script:LevelSide[$lv] = $side
        if ($null -ne $prev -and $prev -ne $side -and (Test-Cooldown 'level')) {
            if ($side -eq 'above') {
                Show-Alert 'up' '关键位突破' ('BTC 站上{0}美元，现价{1}美元' -f (Fmt-Num $lv 0), (Fmt-Num $script:Price 0)) ((Get-FlowCause) + '，站稳才算有效')
            } else {
                Show-Alert 'down' '关键位跌破' ('BTC 跌破{0}美元，现价{1}美元' -f (Fmt-Num $lv 0), (Fmt-Num $script:Price 0)) ((Get-FlowCause) + '，收不回则弱势延续')
            }
        }
    }
}
function On-Trade($side, $szContracts, $price) {
    $btc = $szContracts * 0.01
    $usd = $btc * $price
    [void]$script:Trades.Add(@((Now-Ts), $side, $btc))
    if ($script:Trades.Count -gt 80000) { $script:Trades.RemoveRange(0, 20000) }
    if ($usd -ge $script:Cfg.BigTradeUsd -and (Test-Cooldown 'big_trade')) {
        if ($side -eq 'buy') {
            Show-Alert 'up' '大单买入' ('主动买入{0:F1}枚，约{1:F0}万美元，价{2}美元' -f $btc, ($usd / 10000), (Fmt-Num $price 0)) '大资金市价扫单，买盘强势，看后续有无跟单'
        } else {
            Show-Alert 'down' '大单卖出' ('主动卖出{0:F1}枚，约{1:F0}万美元，价{2}美元' -f $btc, ($usd / 10000), (Fmt-Num $price 0)) '大资金市价扫单，卖盘强势，看后续有无跟单'
        }
    }
}
function Check-Cvd {
    $r5 = Get-Cvd 300
    $c15 = (Get-Cvd 900).Net
    if (([math]::Abs($r5.Net) -ge $script:Cfg.Cvd5mBtc -or [math]::Abs($c15) -ge $script:Cfg.Cvd15mBtc) -and (Test-Cooldown 'cvd')) {
        if ($r5.Net -gt 0) {
            Show-Alert 'up' 'CVD异动' ('CVD 5分钟{0:+0;-0}枚，15分钟{1:+0;-0}枚，现价{2}美元' -f $r5.Net, $c15, (Fmt-Num $script:Price 0)) '主动买盘持续占优，买方在市价吃单'
        } else {
            Show-Alert 'down' 'CVD异动' ('CVD 5分钟{0:+0;-0}枚，15分钟{1:+0;-0}枚，现价{2}美元' -f $r5.Net, $c15, (Fmt-Num $script:Price 0)) '主动卖盘持续占优，卖方在市价砸单'
        }
        return
    }
    $tot = $r5.Buy + $r5.Sell
    if ($tot -ge $script:Cfg.BuyRatioMinVol) {
        $br = $r5.Buy / $tot * 100
        if (($br -ge $script:Cfg.BuyRatioHigh -or $br -le $script:Cfg.BuyRatioLow) -and (Test-Cooldown 'cvd')) {
            if ($br -ge 50) {
                Show-Alert 'up' '主动买卖比异动' ('5分钟主动买占{0:F0}%（成交{1:F0}枚），现价{2}美元' -f $br, $tot, (Fmt-Num $script:Price 0)) '市价单以买入为主，短线买方主导'
            } else {
                Show-Alert 'down' '主动买卖比异动' ('5分钟主动买占{0:F0}%（成交{1:F0}枚），现价{2}美元' -f $br, $tot, (Fmt-Num $script:Price 0)) '市价单以卖出为主，短线卖方主导'
            }
        }
    }
}
function Check-Book {
    if ($null -eq $script:BookRatio) { return }
    if ($script:BookRatio -ge $script:Cfg.BookRatioHigh -and (Test-Cooldown 'book')) {
        Show-Alert 'up' '订单簿失衡' ('买卖盘比{0:F2}，买盘约{1:F0}万/卖盘约{2:F0}万美元（前5档）' -f $script:BookRatio, ($script:BidUsd / 10000), ($script:AskUsd / 10000)) '下方买盘墙厚，支撑强，但也可能是挂单诱多'
    } elseif ($script:BookRatio -le $script:Cfg.BookRatioLow -and (Test-Cooldown 'book')) {
        Show-Alert 'down' '订单簿失衡' ('买卖盘比{0:F2}，买盘约{1:F0}万/卖盘约{2:F0}万美元（前5档）' -f $script:BookRatio, ($script:BidUsd / 10000), ($script:AskUsd / 10000)) '上方卖盘墙厚，阻力强，但也可能是挂单诱空'
    }
}
function Check-Premium {
    if ($null -eq $script:Mark -or $null -eq $script:IndexPx -or $script:IndexPx -eq 0) { return }
    $prem = ($script:Mark - $script:IndexPx) / $script:IndexPx * 100
    if ([math]::Abs($prem) -ge $script:Cfg.PremiumPct -and (Test-Cooldown 'premium')) {
        if ($prem -gt 0) {
            Show-Alert 'up' '标记价溢价异动' ('溢价{0:+0.000;-0.000}%，标记价{1}/指数{2}美元' -f $prem, (Fmt-Num $script:Mark 0), (Fmt-Num $script:IndexPx 0)) '合约比现货贵，多头激进追价'
        } else {
            Show-Alert 'down' '标记价溢价异动' ('溢价{0:+0.000;-0.000}%，标记价{1}/指数{2}美元' -f $prem, (Fmt-Num $script:Mark 0), (Fmt-Num $script:IndexPx 0)) '合约比现货便宜，空头激进砸价'
        }
    }
}
function On-Liq($side, $sz, $price) {
    $usd = $sz * 0.01 * $price
    if ($side -eq 'buy') { $who = '空头爆仓' } else { $who = '多头爆仓' }
    [void]$script:Liqs.Add(@((Now-Ts), $who, $usd))
    if ($usd -ge $script:Cfg.LiqSingleUsd -and (Test-Cooldown 'liquidation')) {
        if ($who -eq '空头爆仓') {
            Show-Alert 'up' '大额空头爆仓' ('单笔约{0:F0}万美元，价{1}美元' -f ($usd / 10000), (Fmt-Num $price 0)) '空头被迫买回平仓，助涨，防连锁轧空'
        } else {
            Show-Alert 'down' '大额多头爆仓' ('单笔约{0:F0}万美元，价{1}美元' -f ($usd / 10000), (Fmt-Num $price 0)) '多头被迫卖出平仓，助跌，防连锁踩踏'
        }
        return
    }
    $liq = Get-Liq5m
    if ([math]::Max($liq.Long, $liq.Short) -ge $script:Cfg.Liq5mTotalUsd -and (Test-Cooldown 'liquidation')) {
        if ($liq.Short -gt $liq.Long) {
            Show-Alert 'up' '爆仓集中' ('5分钟多头爆{0:F0}万/空头爆{1:F0}万美元，现价{2}美元' -f ($liq.Long / 10000), ($liq.Short / 10000), (Fmt-Num $script:Price 0)) '空头连锁爆仓买回，短线逼空'
        } else {
            Show-Alert 'down' '爆仓集中' ('5分钟多头爆{0:F0}万/空头爆{1:F0}万美元，现价{2}美元' -f ($liq.Long / 10000), ($liq.Short / 10000), (Fmt-Num $script:Price 0)) '多头连锁爆仓卖出，短线踩踏'
        }
    }
}
function Check-Indicators($ind) {
    # RSI 穿越 70 / 30
    foreach ($tf in @('5m', '15m')) {
        $val = $ind.('rsi' + $tf)
        if ($null -eq $val) { continue }
        $val = [double]$val
        $k70 = 'rsi' + $tf + '_70'; $k30 = 'rsi' + $tf + '_30'
        $old70 = $script:PrevInd[$k70]; $old30 = $script:PrevInd[$k30]
        if ($null -ne $old70 -and $old70 -lt 70 -and $val -ge 70 -and (Test-Cooldown 'indicator')) {
            Show-Alert 'neutral' ("RSI($tf)过热") ('RSI上穿70，现价{0}美元' -f (Fmt-Num $script:Price 0)) '短线涨过头，防回落'
        } elseif ($null -ne $old70 -and $old70 -gt 70 -and $val -le 70 -and (Test-Cooldown 'indicator')) {
            Show-Alert 'neutral' ("RSI($tf)降温") ('RSI回落至70下方，现价{0}美元' -f (Fmt-Num $script:Price 0)) '过热解除，动能转弱'
        }
        if ($null -ne $old30 -and $old30 -lt 30 -and $val -ge 30 -and (Test-Cooldown 'indicator')) {
            Show-Alert 'neutral' ("RSI($tf)回暖") ('RSI回升至30上方，现价{0}美元' -f (Fmt-Num $script:Price 0)) '超卖解除，有反弹修复迹象'
        } elseif ($null -ne $old30 -and $old30 -gt 30 -and $val -le 30 -and (Test-Cooldown 'indicator')) {
            Show-Alert 'neutral' ("RSI($tf)超卖") ('RSI下穿30，现价{0}美元' -f (Fmt-Num $script:Price 0)) '短线跌过头，防反弹'
        }
        $script:PrevInd[$k70] = $val; $script:PrevInd[$k30] = $val
    }
    # MACD 金叉死叉（15分钟，币安现货K线）
    if ($null -ne $ind.macd_dif -and $null -ne $ind.macd_dea) {
        $diff = [double]$ind.macd_dif - [double]$ind.macd_dea
        $old = $script:PrevInd['macd_diff']
        if ($null -ne $old -and $old -le 0 -and $diff -gt 0 -and (Test-Cooldown 'indicator')) {
            Show-Alert 'up' 'MACD金叉(15m)' ('现价{0}美元' -f (Fmt-Num $script:Price 0)) '短线动能由空转多'
        } elseif ($null -ne $old -and $old -ge 0 -and $diff -lt 0 -and (Test-Cooldown 'indicator')) {
            Show-Alert 'down' 'MACD死叉(15m)' ('现价{0}美元' -f (Fmt-Num $script:Price 0)) '短线动能由多转空'
        }
        $script:PrevInd['macd_diff'] = $diff
    }
    # EMA20/50 金叉死叉（15分钟）
    if ($null -ne $ind.ema20_15m -and $null -ne $ind.ema50_15m) {
        $diff = [double]$ind.ema20_15m - [double]$ind.ema50_15m
        $old = $script:PrevInd['ema_diff']
        if ($null -ne $old -and $old -le 0 -and $diff -gt 0 -and (Test-Cooldown 'indicator')) {
            Show-Alert 'up' 'EMA金叉(15m)' ('EMA20上穿EMA50，现价{0}美元' -f (Fmt-Num $script:Price 0)) '短线趋势转多'
        } elseif ($null -ne $old -and $old -ge 0 -and $diff -lt 0 -and (Test-Cooldown 'indicator')) {
            Show-Alert 'down' 'EMA死叉(15m)' ('EMA20下穿EMA50，现价{0}美元' -f (Fmt-Num $script:Price 0)) '短线趋势转空'
        }
        $script:PrevInd['ema_diff'] = $diff
    }
    # 布林突破（5分钟）
    if ($null -ne $script:Price -and $null -ne $ind.boll_up -and $null -ne $ind.boll_low) {
        if ($script:Price -gt [double]$ind.boll_up) { $state = 'above' }
        elseif ($script:Price -lt [double]$ind.boll_low) { $state = 'below' }
        else { $state = 'in' }
        $old = $script:PrevInd['boll_state']
        if ($null -ne $old -and $old -ne $state -and $state -ne 'in' -and (Test-Cooldown 'indicator')) {
            if ($state -eq 'above') {
                Show-Alert 'up' '布林突破(5m)' ('价格冲出上轨{0}美元，现价{1}美元' -f (Fmt-Num ([double]$ind.boll_up) 0), (Fmt-Num $script:Price 0)) ('短线强势，但冲出轨道也容易回抽，' + (Get-FlowCause))
            } else {
                Show-Alert 'down' '布林下破(5m)' ('价格跌破下轨{0}美元，现价{1}美元' -f (Fmt-Num ([double]$ind.boll_low) 0), (Fmt-Num $script:Price 0)) ('短线弱势，但跌出轨道也容易反抽，' + (Get-FlowCause))
            }
        }
        $script:PrevInd['boll_state'] = $state
    }
    # 成交量放大
    if ($null -ne $ind.vol_ratio -and [double]$ind.vol_ratio -ge $script:Cfg.VolumeSpikeMult -and (Test-Cooldown 'indicator')) {
        $p5 = Get-ChgPct $script:Prices 300 $script:Price
        if ($null -eq $p5) { $p5 = 0 }
        if ($p5 -ge 0) { $dir = 'up' } else { $dir = 'down' }
        Show-Alert $dir '成交量异动' ('5分钟成交量放大至均量{0:F1}倍，同期价格{1:+0.00;-0.00}%' -f [double]$ind.vol_ratio, $p5) (Get-FlowCause)
    }
}

# ---------------- 状态条闪烁（异动时绿/红/黄闪，时长可设置） ----------------
$script:FlashUntil = 0
$script:FlashColor = $null
$script:FlashOn = $false
$script:FlashTimer = New-Object System.Windows.Forms.Timer
$script:FlashTimer.Interval = 280
$script:FlashTimer.Add_Tick({
    if ((Now-Ts) -ge $script:FlashUntil) {
        $script:FlashTimer.Stop()
        $script:FlashOn = $false
        if ($null -ne $script:Bar) { $script:Bar.BackColor = $script:ColBg }
        return
    }
    $script:FlashOn = -not $script:FlashOn
    if ($null -ne $script:Bar) {
        if ($script:FlashOn) { $script:Bar.BackColor = $script:FlashColor }
        else { $script:Bar.BackColor = $script:ColBg }
    }
})
function Start-BarFlash($dir) {
    if ($script:Settings.FlashSeconds -le 0) { return }
    if ($dir -eq 'up') { $script:FlashColor = $script:ColUp }
    elseif ($dir -eq 'down') { $script:FlashColor = $script:ColDown }
    else { $script:FlashColor = $script:ColWarn }
    $script:FlashUntil = (Now-Ts) + $script:Settings.FlashSeconds
    $script:FlashOn = $true
    if ($null -ne $script:Bar) { $script:Bar.BackColor = $script:FlashColor }
    $script:FlashTimer.Start()
}

# ---------------- 状态条（右键打开设置） ----------------
$work = [System.Windows.Forms.Screen]::PrimaryScreen.WorkingArea
$script:Bar = New-Object System.Windows.Forms.Form
$script:Bar.FormBorderStyle = 'None'
$script:Bar.ShowInTaskbar = $false
$script:Bar.TopMost = $true
$script:Bar.StartPosition = 'Manual'
$script:Bar.BackColor = $script:ColBg
$script:Bar.Opacity = 0
$script:Bar.Size = New-Object System.Drawing.Size(212, 52)
$script:Bar.Location = New-Object System.Drawing.Point(($work.Right - 228), ($work.Bottom - 68))
$script:Bar.Text = 'BTC异动监控'
$script:Bar.Tag = @{ BorderColor = $script:ColBorder }
$script:Bar.Add_Paint({
    param($sender, $e)
    $pen = New-Object System.Drawing.Pen($sender.Tag.BorderColor, 1)
    $e.Graphics.DrawRectangle($pen, 0, 0, ($sender.Width - 1), ($sender.Height - 1))
    $pen.Dispose()
})

$script:AccentLine = New-Object System.Windows.Forms.Panel
$script:AccentLine.BackColor = $script:ColAccent
$script:AccentLine.Location = New-Object System.Drawing.Point(0, 0)
$script:AccentLine.Size = New-Object System.Drawing.Size(212, 3)
$script:Bar.Controls.Add($script:AccentLine)

$script:LblDot = New-Object System.Windows.Forms.Label
$script:LblDot.Text = '●'
$script:LblDot.Font = New-Object System.Drawing.Font('Microsoft YaHei UI', 14, [System.Drawing.FontStyle]::Bold)
$script:LblDot.ForeColor = $script:ColWarn
$script:LblDot.Location = New-Object System.Drawing.Point(4, 0)
$script:LblDot.Size = New-Object System.Drawing.Size(20, 52)
$script:LblDot.TextAlign = 'MiddleCenter'
$script:Bar.Controls.Add($script:LblDot)

$script:LblPrice = New-Object System.Windows.Forms.Label
$script:LblPrice.Text = '连接中'
$script:LblPrice.Font = New-Object System.Drawing.Font('Segoe UI', 16, [System.Drawing.FontStyle]::Bold)
$script:LblPrice.ForeColor = $script:ColPrice
$script:LblPrice.Location = New-Object System.Drawing.Point(26, 0)
$script:LblPrice.Size = New-Object System.Drawing.Size(102, 52)
$script:LblPrice.TextAlign = 'MiddleLeft'
$script:Bar.Controls.Add($script:LblPrice)

$script:Lbl24 = New-Object System.Windows.Forms.Label
$script:Lbl24.Text = ''
$script:Lbl24.Font = New-Object System.Drawing.Font('Segoe UI', 13, [System.Drawing.FontStyle]::Bold)
$script:Lbl24.ForeColor = $script:ColMuted
$script:Lbl24.Location = New-Object System.Drawing.Point(130, 0)
$script:Lbl24.Size = New-Object System.Drawing.Size(80, 52)
$script:Lbl24.TextAlign = 'MiddleLeft'
$script:Bar.Controls.Add($script:Lbl24)

# ---------------- 状态条布局：任务栏贴合 / 桌面悬浮 ----------------
$script:BarEffectiveMode = 'floating'
function Layout-Bar([switch]$ResetPosition) {
    $screen = [System.Windows.Forms.Screen]::PrimaryScreen
    $b = $screen.Bounds
    $w = $screen.WorkingArea
    $bottomH = $b.Bottom - $w.Bottom   # 底部任务栏高度（工作区与全屏之差）
    $topH = $w.Top - $b.Top            # 顶部任务栏高度
    $effective = 'floating'
    if ($script:Settings.BarMode -eq 'taskbar' -and ($bottomH -ge 28 -or $topH -ge 28)) {
        $effective = 'taskbar'
    }
    $script:BarEffectiveMode = $effective
    if ($effective -eq 'taskbar') {
        # 贴合任务栏：高度与任务栏一致，右边缘停在托盘「^」箭头左侧（右侧预留BarReserve px，覆盖托盘图标+^箭头+日期，不压任何图标）
        if ($bottomH -ge 28) { $taskH = $bottomH; $taskTop = $w.Bottom }
        else { $taskH = $topH; $taskTop = $b.Top }
        $height = [int][math]::Min(64, [math]::Max(32, $taskH))
        $width = 212  # 圆点+价格+24h涨跌，大字号看清，右边缘仍停在^左侧（预留不变）
        $x = $b.Right - [int]$script:Settings.BarReserve - $width
        $y = $taskTop + [int][math]::Max(0, ($taskH - $height) / 2)
        $script:Bar.Size = New-Object System.Drawing.Size($width, $height)
        $script:Bar.Location = New-Object System.Drawing.Point($x, $y)
        $script:AccentLine.Visible = $false
        $script:Bar.Tag.BorderColor = $script:ColBg
    } else {
        $width = 212; $height = 52
        $script:Bar.Size = New-Object System.Drawing.Size($width, $height)
        if ($ResetPosition) {
            $script:Bar.Location = New-Object System.Drawing.Point(($w.Right - $width - 16), ($w.Bottom - $height - 16))
        }
        $script:AccentLine.Visible = $true
        $script:AccentLine.Size = New-Object System.Drawing.Size($width, 3)
        $script:Bar.Tag.BorderColor = $script:ColBorder
    }
    $script:LblDot.Location = New-Object System.Drawing.Point(4, 0)
    $script:LblDot.Size = New-Object System.Drawing.Size(20, $height)
    $script:LblPrice.Location = New-Object System.Drawing.Point(26, 0)
    $script:LblPrice.Size = New-Object System.Drawing.Size(102, $height)
    $script:Lbl24.Location = New-Object System.Drawing.Point(130, 0)
    $script:Lbl24.Size = New-Object System.Drawing.Size(($width - 132), $height)
    $script:Bar.Invalidate()
}
Layout-Bar -ResetPosition

# ---------------- 右键设置菜单 ----------------
$script:Menu = New-Object System.Windows.Forms.ContextMenuStrip
$script:Menu.BackColor = $script:ColPanel
$script:Menu.ForeColor = $script:ColText
$script:Menu.Font = New-Object System.Drawing.Font('Microsoft YaHei UI', 10)
$script:SettingItems = New-Object System.Collections.ArrayList

function Add-SettingSubmenu($title, $group, $options, $parentMenu) {
    # options: @(@{ Text='深空黑'; Value='dark' }, ...)；parentMenu 不传则挂在根菜单
    $parent = New-Object System.Windows.Forms.ToolStripMenuItem($title)
    if ($null -ne $parentMenu) { [void]$parentMenu.DropDownItems.Add($parent) }
    else { [void]$script:Menu.Items.Add($parent) }
    foreach ($opt in $options) {
        $item = New-Object System.Windows.Forms.ToolStripMenuItem($opt.Text)
        $item.Tag = @{ Group = $group; Value = $opt.Value }
        $item.Add_Click({
            param($sender, $e)
            $grp = $sender.Tag.Group; $val = $sender.Tag.Value
            switch ($grp) {
                'Theme'        { $script:Settings.Theme = $val; Apply-Theme; Layout-Bar }
                'BarMode'      { $script:Settings.BarMode = $val; Layout-Bar -ResetPosition; Move-Popups }
                'BarReserve'   { $script:Settings.BarReserve = [int]$val; Layout-Bar }
                'FlashSeconds' { $script:Settings.FlashSeconds = [int]$val }
                'PopupCorner'  { $script:Settings.PopupCorner = $val; Move-Popups }
                'PopupOrder'   { $script:Settings.PopupOrder = $val; Move-Popups }
                'PopupMax'     {
                    $script:Settings.PopupMax = [int]$val
                    while ($script:Popups.Count -gt $script:Settings.PopupMax) { Close-Popup $script:Popups[0] -NoFill }
                }
                'PopupSeconds' {
                    $script:Settings.PopupSeconds = [int]$val
                    if ([int]$val -eq 0) {
                        # 切到常驻:现有弹窗不再自动消失,排队中的旧异动作废(之后新弹窗挤出最旧的)
                        $script:AlertQueue.Clear()
                        foreach ($p in $script:Popups) { $p.Tag.ExpireAt = 0 }
                    } else {
                        # 切回定时:现有弹窗从现在起按新停留时间计时关闭
                        foreach ($p in $script:Popups) { $p.Tag.ExpireAt = (Now-Ts) + [int]$val }
                    }
                }
                'PopupSize'    { $script:Settings.PopupSize = $val }
                'BarOpacity'   { $script:Settings.BarOpacity = [double]$val; $script:Bar.Opacity = [double]$val }
                'SoundStyle'   {
                    $script:Settings.SoundStyle = $val
                    if ($val -eq 'mute') { $script:Muted = $true }
                    else { $script:Muted = $false; Play-AlertSound 'up' -Force }
                    $script:Settings.Muted = $script:Muted
                }
            }
            Save-Settings
            Refresh-SettingChecks
        })
        [void]$parent.DropDownItems.Add($item)
        [void]$script:SettingItems.Add($item)
    }
    return $parent
}
function Refresh-SettingChecks {
    foreach ($item in $script:SettingItems) {
        $cur = $script:Settings[$item.Tag.Group]
        $item.Checked = ([string]$cur -eq [string]$item.Tag.Value)
    }
    if ($null -ne $script:MenuPopupMaxCustom) {
        $script:MenuPopupMaxCustom.Text = '自定义…（当前 ' + [int]$script:Settings.PopupMax + ' 条）'
        $script:MenuPopupMaxCustom.Checked = (@(1,2,3,4,5,6,8,10,12) -notcontains [int]$script:Settings.PopupMax)
    }
    $script:MenuMute.Checked = ($script:Muted -or $script:Settings.SoundStyle -eq 'mute')
    $script:MenuPause.Checked = $script:Paused
    if ($null -ne $script:MenuAutoStart) { $script:MenuAutoStart.Checked = (Test-AutoStart) }
}

# ---------------- 开机自启动（启动文件夹快捷方式） ----------------
# 开启：在用户启动文件夹放一个指向同目录「启动.bat」的快捷方式，开机自动运行；
# 关闭：删掉该快捷方式。打勾状态以快捷方式实际是否存在为准，不存 config.json。
$script:AutoStartLink = Join-Path ([Environment]::GetFolderPath('Startup')) 'BTC异动监控.lnk'
function Test-AutoStart {
    return (Test-Path -LiteralPath $script:AutoStartLink)
}
function Set-AutoStart($enable) {
    if ($enable) {
        $batPath = Join-Path $PSScriptRoot '启动.bat'
        $shell = New-Object -ComObject WScript.Shell
        try {
            $shortcut = $shell.CreateShortcut($script:AutoStartLink)
            $shortcut.TargetPath = $batPath
            $shortcut.WorkingDirectory = $PSScriptRoot
            $shortcut.Description = 'BTC异动监控（便携版）开机自启动'
            $shortcut.WindowStyle = 7
            $shortcut.Save()
        } finally {
            [void][System.Runtime.InteropServices.Marshal]::ReleaseComObject($shell)
        }
    } else {
        if (Test-Path -LiteralPath $script:AutoStartLink) {
            Remove-Item -LiteralPath $script:AutoStartLink -Force
        }
    }
}

[void](Add-SettingSubmenu '显示模式' 'BarMode' @(
    @{ Text = '任务栏内嵌（停在托盘^箭头左侧）'; Value = 'taskbar' },
    @{ Text = '桌面悬浮（可拖动）'; Value = 'floating' }
))
[void](Add-SettingSubmenu '主题样式' 'Theme' @(
    @{ Text = '深空黑'; Value = 'dark' },
    @{ Text = '浅色简约'; Value = 'light' },
    @{ Text = '比特币橙'; Value = 'orange' },
    @{ Text = '青色科技'; Value = 'cyan' }
))
$menuPopup = New-Object System.Windows.Forms.ToolStripMenuItem('弹窗设置')
[void]$script:Menu.Items.Add($menuPopup)
[void](Add-SettingSubmenu '弹出位置' 'PopupCorner' @(
    @{ Text = '右下'; Value = 'bottomRight' },
    @{ Text = '右上'; Value = 'topRight' },
    @{ Text = '左下'; Value = 'bottomLeft' },
    @{ Text = '左上'; Value = 'topLeft' }
) $menuPopup)
[void](Add-SettingSubmenu '最新弹窗位置' 'PopupOrder' @(
    @{ Text = '最新贴边（下角在最下/上角在最上）'; Value = 'edge' },
    @{ Text = '最新靠里（下角在最上/上角在最下）'; Value = 'far' }
) $menuPopup)
$menuPopupMax = Add-SettingSubmenu '同时显示条数' 'PopupMax' @(
    @{ Text = '1条'; Value = 1 },
    @{ Text = '2条'; Value = 2 },
    @{ Text = '3条'; Value = 3 },
    @{ Text = '4条'; Value = 4 },
    @{ Text = '5条'; Value = 5 },
    @{ Text = '6条'; Value = 6 },
    @{ Text = '8条'; Value = 8 },
    @{ Text = '10条'; Value = 10 },
    @{ Text = '12条'; Value = 12 }
) $menuPopup
# 自定义条数:弹小窗口填数字(1-12),菜单里显示当前自定义值
$script:MenuPopupMaxCustom = New-Object System.Windows.Forms.ToolStripMenuItem('自定义…')
$script:MenuPopupMaxCustom.Add_Click({
    $dlg = New-Object System.Windows.Forms.Form
    $dlg.Text = '自定义同时显示条数'
    $dlg.FormBorderStyle = 'FixedDialog'
    $dlg.MaximizeBox = $false; $dlg.MinimizeBox = $false
    $dlg.StartPosition = 'CenterScreen'
    $dlg.TopMost = $true
    $dlg.ClientSize = New-Object System.Drawing.Size(280, 118)
    $dlg.BackColor = $script:ColPanel; $dlg.ForeColor = $script:ColText
    $dlg.Font = New-Object System.Drawing.Font('Microsoft YaHei UI', 10)
    $lbl = New-Object System.Windows.Forms.Label
    $lbl.Text = '同时最多显示几条弹窗（1-12）：'
    $lbl.Location = New-Object System.Drawing.Point(16, 14)
    $lbl.AutoSize = $true
    $dlg.Controls.Add($lbl)
    $num = New-Object System.Windows.Forms.NumericUpDown
    $num.Minimum = 1; $num.Maximum = 12
    $num.Value = [math]::Min(12, [math]::Max(1, [int]$script:Settings.PopupMax))
    $num.Location = New-Object System.Drawing.Point(16, 42)
    $num.Size = New-Object System.Drawing.Size(110, 26)
    $dlg.Controls.Add($num)
    $btnOk = New-Object System.Windows.Forms.Button
    $btnOk.Text = '确定'
    $btnOk.Location = New-Object System.Drawing.Point(150, 76)
    $btnOk.Size = New-Object System.Drawing.Size(56, 28)
    $btnOk.DialogResult = [System.Windows.Forms.DialogResult]::OK
    $dlg.Controls.Add($btnOk)
    $btnCancel = New-Object System.Windows.Forms.Button
    $btnCancel.Text = '取消'
    $btnCancel.Location = New-Object System.Drawing.Point(212, 76)
    $btnCancel.Size = New-Object System.Drawing.Size(56, 28)
    $btnCancel.DialogResult = [System.Windows.Forms.DialogResult]::Cancel
    $dlg.Controls.Add($btnCancel)
    $dlg.AcceptButton = $btnOk; $dlg.CancelButton = $btnCancel
    if ($dlg.ShowDialog() -eq [System.Windows.Forms.DialogResult]::OK) {
        $script:Settings.PopupMax = [int]$num.Value
        while ($script:Popups.Count -gt $script:Settings.PopupMax) { Close-Popup $script:Popups[0] -NoFill }
        Save-Settings
        Refresh-SettingChecks
    }
    $dlg.Dispose()
})
[void]$menuPopupMax.DropDownItems.Add($script:MenuPopupMaxCustom)
[void](Add-SettingSubmenu '停留时间' 'PopupSeconds' @(
    @{ Text = '3秒'; Value = 3 },
    @{ Text = '5秒'; Value = 5 },
    @{ Text = '8秒'; Value = 8 },
    @{ Text = '12秒'; Value = 12 },
    @{ Text = '20秒'; Value = 20 },
    @{ Text = '常驻（手动点击关闭）'; Value = 0 }
) $menuPopup)
[void](Add-SettingSubmenu '弹窗大小' 'PopupSize' @(
    @{ Text = '小'; Value = 'small' },
    @{ Text = '中'; Value = 'medium' },
    @{ Text = '大'; Value = 'large' },
    @{ Text = '特大'; Value = 'xlarge' }
) $menuPopup)
$menuBar = New-Object System.Windows.Forms.ToolStripMenuItem('状态条设置')
[void]$script:Menu.Items.Add($menuBar)
[void](Add-SettingSubmenu '异动闪烁时长' 'FlashSeconds' @(
    @{ Text = '不闪'; Value = 0 },
    @{ Text = '2秒'; Value = 2 },
    @{ Text = '4秒'; Value = 4 },
    @{ Text = '8秒'; Value = 8 }
) $menuBar)
[void](Add-SettingSubmenu '状态条透明度' 'BarOpacity' @(
    @{ Text = '不透明'; Value = 1.0 },
    @{ Text = '90%'; Value = 0.9 },
    @{ Text = '80%'; Value = 0.8 },
    @{ Text = '65%'; Value = 0.65 }
) $menuBar)
[void](Add-SettingSubmenu '任务栏预留宽度（状态条停在^箭头左侧）' 'BarReserve' @(
    @{ Text = '标准（图标少时用）'; Value = 220 },
    @{ Text = '宽（默认，不压图标）'; Value = 340 },
    @{ Text = '特宽（图标特别多时用）'; Value = 460 }
) $menuBar)
[void](Add-SettingSubmenu '报警声音（点选试听）' 'SoundStyle' @(
    @{ Text = '经典蜂鸣'; Value = 'classic' },
    @{ Text = '清脆叮咚'; Value = 'ding' },
    @{ Text = '低沉警报'; Value = 'alarm' },
    @{ Text = '静音'; Value = 'mute' }
))
[void]$script:Menu.Items.Add((New-Object System.Windows.Forms.ToolStripSeparator))

$script:MenuMute = New-Object System.Windows.Forms.ToolStripMenuItem('静音')
$script:MenuMute.Add_Click({
    if ($script:Muted -or $script:Settings.SoundStyle -eq 'mute') {
        $script:Muted = $false
        if ($script:Settings.SoundStyle -eq 'mute') { $script:Settings.SoundStyle = 'classic' }
    } else { $script:Muted = $true }
    $script:Settings.Muted = $script:Muted
    Save-Settings; Refresh-SettingChecks
})
[void]$script:Menu.Items.Add($script:MenuMute)

$script:MenuPause = New-Object System.Windows.Forms.ToolStripMenuItem('暂停监控弹窗')
$script:MenuPause.Add_Click({
    $script:Paused = -not $script:Paused
    $script:Settings.Paused = $script:Paused
    if ($script:Paused) { $script:LblDot.ForeColor = $script:ColWarn }
    Save-Settings; Refresh-SettingChecks
})
[void]$script:Menu.Items.Add($script:MenuPause)

$script:MenuAutoStart = New-Object System.Windows.Forms.ToolStripMenuItem('开机自启动')
$script:MenuAutoStart.Add_Click({
    $enable = -not (Test-AutoStart)
    try {
        Set-AutoStart $enable
        if ($enable) {
            Show-Alert 'up' '开机自启动已开启' '下次开机自动运行监控' '在启动文件夹创建了快捷方式；移动了本文件夹后请关掉再重新开启一次' -Force
        } else {
            Show-Alert 'neutral' '开机自启动已关闭' '下次开机不再自动运行' '启动文件夹里的快捷方式已删除' -Force
        }
    } catch {
        Show-Alert 'neutral' '开机自启动设置失败' '没能修改启动文件夹' $_.Exception.Message -Force
    }
    Refresh-SettingChecks
})
[void]$script:Menu.Items.Add($script:MenuAutoStart)

$menuTest = New-Object System.Windows.Forms.ToolStripMenuItem('测试弹窗')
$menuTest.Add_Click({
    Show-Alert 'up' '测试弹窗' ('BTC 现价{0}美元，监控运行中' -f (Fmt-Num $script:Price 0)) '这是一条测试，真实异动就长这样' -Force
})
[void]$script:Menu.Items.Add($menuTest)

$menuExit = New-Object System.Windows.Forms.ToolStripMenuItem('退出')
$menuExit.Add_Click({ $script:Bar.Close() })
[void]$script:Menu.Items.Add($menuExit)

$script:Bar.ContextMenuStrip = $script:Menu
foreach ($ctl in @($script:AccentLine, $script:LblDot, $script:LblPrice, $script:Lbl24)) {
    $ctl.ContextMenuStrip = $script:Menu
}
Apply-Theme
Refresh-SettingChecks
if ($script:Paused) { $script:LblDot.ForeColor = $script:ColWarn }

# 拖动状态条
$script:DragOffset = $null
$dragDown = {
    if ($script:BarEffectiveMode -eq 'taskbar') { return }
    if ($_.Button -eq [System.Windows.Forms.MouseButtons]::Left) {
        $pos = [System.Windows.Forms.Cursor]::Position
        $script:DragOffset = New-Object System.Drawing.Point(($pos.X - $script:Bar.Left), ($pos.Y - $script:Bar.Top))
    }
}
$dragMove = {
    if ($null -ne $script:DragOffset -and $_.Button -eq [System.Windows.Forms.MouseButtons]::Left) {
        $pos = [System.Windows.Forms.Cursor]::Position
        $script:Bar.Location = New-Object System.Drawing.Point(($pos.X - $script:DragOffset.X), ($pos.Y - $script:DragOffset.Y))
    }
}
$dragUp = { $script:DragOffset = $null }
foreach ($ctl in @($script:Bar, $script:AccentLine, $script:LblDot, $script:LblPrice, $script:Lbl24)) {
    $ctl.Add_MouseDown($dragDown)
    $ctl.Add_MouseMove($dragMove)
    $ctl.Add_MouseUp($dragUp)
}
# 状态条先定位、透明，显示后恢复透明度，避免左上角闪一下
$script:Bar.Add_Shown({ $script:Bar.Opacity = $script:Settings.BarOpacity })
$script:Bar.Add_FormClosed({
    try { $script:Mutex.ReleaseMutex() } catch { }
    [System.Windows.Forms.Application]::Exit()
    [Environment]::Exit(0)
})

# ---------------- 后台：欧易实时推送 ----------------
$script:WsScript = @'
$ErrorActionPreference = 'Stop'
[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
$subscribe = '{"op":"subscribe","args":[' +
  '{"channel":"tickers","instId":"BTC-USDT-SWAP"},' +
  '{"channel":"open-interest","instId":"BTC-USDT-SWAP"},' +
  '{"channel":"funding-rate","instId":"BTC-USDT-SWAP"},' +
  '{"channel":"liquidation-orders","instType":"SWAP"},' +
  '{"channel":"trades","instId":"BTC-USDT-SWAP"},' +
  '{"channel":"books5","instId":"BTC-USDT-SWAP"},' +
  '{"channel":"mark-price","instId":"BTC-USDT-SWAP"},' +
  '{"channel":"index-tickers","instId":"BTC-USD"}]}'
while ($true) {
    $ws = $null
    try {
        $Queue.Enqueue('STATUS:connecting')
        $ws = New-Object System.Net.WebSockets.ClientWebSocket
        $uri = New-Object Uri('wss://ws.okx.com/ws/v5/public')
        $ws.ConnectAsync($uri, [Threading.CancellationToken]::None).Wait()
        $bytes = [Text.Encoding]::UTF8.GetBytes($subscribe)
        $seg = [System.ArraySegment[byte]]::new($bytes)
        $ws.SendAsync($seg, [System.Net.WebSockets.WebSocketMessageType]::Text, $true, [Threading.CancellationToken]::None).Wait()
        $Queue.Enqueue('STATUS:connected')
        $buffer = New-Object byte[] 65536
        while ($ws.State -eq [System.Net.WebSockets.WebSocketState]::Open) {
            $ms = New-Object IO.MemoryStream
            $closed = $false
            do {
                $recvSeg = [System.ArraySegment[byte]]::new($buffer)
                $task = $ws.ReceiveAsync($recvSeg, [Threading.CancellationToken]::None)
                while (-not $task.Wait(25000)) {
                    $ping = [Text.Encoding]::UTF8.GetBytes('ping')
                    $pingSeg = [System.ArraySegment[byte]]::new($ping)
                    $ws.SendAsync($pingSeg, [System.Net.WebSockets.WebSocketMessageType]::Text, $true, [Threading.CancellationToken]::None).Wait()
                }
                $result = $task.Result
                if ($result.MessageType -eq [System.Net.WebSockets.WebSocketMessageType]::Close) { $closed = $true; break }
                $ms.Write($buffer, 0, $result.Count)
            } while (-not $result.EndOfMessage)
            if ($closed) { break }
            $text = [Text.Encoding]::UTF8.GetString($ms.ToArray())
            $ms.Dispose()
            if ($text -ne 'pong' -and $text.Length -gt 0) { $Queue.Enqueue($text) }
        }
    } catch {
        $Queue.Enqueue('STATUS:reconnecting')
    } finally {
        if ($null -ne $ws) { try { $ws.Dispose() } catch { } }
    }
    Start-Sleep -Seconds 5
}
'@

# ---------------- 后台：币安现货K线指标（每60秒） ----------------
$script:IndScript = @'
$ErrorActionPreference = 'Stop'
[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
function Get-EmaSeries($vals, $n) {
    $out = New-Object System.Collections.ArrayList
    if ($vals.Count -lt $n) { return $out }
    $k = 2.0 / ($n + 1)
    $sum = 0.0
    for ($i = 0; $i -lt $n; $i++) { $sum += $vals[$i] }
    $ema = $sum / $n
    [void]$out.Add($ema)
    for ($i = $n; $i -lt $vals.Count; $i++) {
        $ema = $vals[$i] * $k + $ema * (1 - $k)
        [void]$out.Add($ema)
    }
    return $out
}
function Get-Rsi($vals, $n) {
    if ($vals.Count -le $n) { return $null }
    $gain = 0.0; $loss = 0.0
    for ($i = 1; $i -le $n; $i++) {
        $d = $vals[$i] - $vals[$i - 1]
        if ($d -gt 0) { $gain += $d } else { $loss -= $d }
    }
    $gain = $gain / $n; $loss = $loss / $n
    for ($i = $n + 1; $i -lt $vals.Count; $i++) {
        $d = $vals[$i] - $vals[$i - 1]
        $g = 0.0; $l = 0.0
        if ($d -gt 0) { $g = $d } else { $l = -$d }
        $gain = ($gain * ($n - 1) + $g) / $n
        $loss = ($loss * ($n - 1) + $l) / $n
    }
    if ($loss -eq 0) { return 100.0 }
    return 100 - 100 / (1 + $gain / $loss)
}
function Get-Candles($interval) {
    $url = 'https://data-api.binance.vision/api/v3/klines?symbol=BTCUSDT&interval=' + $interval + '&limit=200'
    $data = Invoke-RestMethod -Uri $url -TimeoutSec 15 -Headers @{ 'User-Agent' = 'Mozilla/5.0' }
    $closes = New-Object System.Collections.ArrayList
    $vols = New-Object System.Collections.ArrayList
    foreach ($row in $data) {
        [void]$closes.Add([double]::Parse([string]$row[4], [Globalization.CultureInfo]::InvariantCulture))
        [void]$vols.Add([double]::Parse([string]$row[5], [Globalization.CultureInfo]::InvariantCulture))
    }
    return @{ Closes = $closes; Vols = $vols }
}
while ($true) {
    try {
        $ind = @{}
        $c5 = Get-Candles '5m'
        if ($c5.Closes.Count -ge 30) {
            $ind.rsi5m = Get-Rsi $c5.Closes 14
            $last20 = $c5.Closes[($c5.Closes.Count - 20)..($c5.Closes.Count - 1)]
            $mean = ($last20 | Measure-Object -Average).Average
            $varSum = 0.0
            foreach ($v in $last20) { $varSum += ($v - $mean) * ($v - $mean) }
            $sd = [math]::Sqrt($varSum / 20)
            $ind.boll_up = $mean + 2 * $sd
            $ind.boll_low = $mean - 2 * $sd
            if ($c5.Vols.Count -ge 22) {
                $avgVol = ($c5.Vols[($c5.Vols.Count - 22)..($c5.Vols.Count - 3)] | Measure-Object -Average).Average
                if ($avgVol -gt 0) { $ind.vol_ratio = $c5.Vols[$c5.Vols.Count - 2] / $avgVol }
            }
        }
        $c15 = Get-Candles '15m'
        if ($c15.Closes.Count -ge 60) {
            $ind.rsi15m = Get-Rsi $c15.Closes 14
            $e20 = Get-EmaSeries $c15.Closes 20
            $e50 = Get-EmaSeries $c15.Closes 50
            if ($e20.Count -gt 0) { $ind.ema20_15m = $e20[$e20.Count - 1] }
            if ($e50.Count -gt 0) { $ind.ema50_15m = $e50[$e50.Count - 1] }
            $e12 = Get-EmaSeries $c15.Closes 12
            $e26 = Get-EmaSeries $c15.Closes 26
            if ($e12.Count -gt 0 -and $e26.Count -gt 0) {
                $offset = $e12.Count - $e26.Count
                $dif = New-Object System.Collections.ArrayList
                for ($i = 0; $i -lt $e26.Count; $i++) { [void]$dif.Add($e12[$i + $offset] - $e26[$i]) }
                $dea = Get-EmaSeries $dif 9
                if ($dea.Count -gt 0) {
                    $ind.macd_dif = $dif[$dif.Count - 1]
                    $ind.macd_dea = $dea[$dea.Count - 1]
                }
            }
        }
        $Queue.Enqueue('IND:' + ($ind | ConvertTo-Json -Compress))
    } catch {
        # 指标拉取失败不崩，下一轮再试
    }
    Start-Sleep -Seconds 60
}
'@

function Start-Background($scriptText) {
    $rs = [runspacefactory]::CreateRunspace()
    $rs.ApartmentState = 'MTA'
    $rs.ThreadOptions = 'ReuseThread'
    $rs.Open()
    $rs.SessionStateProxy.SetVariable('Queue', $script:Queue)
    $ps = [powershell]::Create()
    $ps.Runspace = $rs
    [void]$ps.AddScript($scriptText)
    [void]$ps.BeginInvoke()
    return $ps
}

# ---------------- 消息处理 ----------------
function Process-Message($text) {
    if ($text -eq 'STATUS:connected') {
        $script:Connected = $true
        $script:LblDot.ForeColor = $script:ColUp
        return
    }
    if ($text -eq 'STATUS:connecting' -or $text -eq 'STATUS:reconnecting') {
        $script:Connected = $false
        $script:LblDot.ForeColor = $script:ColWarn
        if ($null -eq $script:Price) { $script:LblPrice.Text = '重连中' }
        return
    }
    if ($text.StartsWith('IND:')) {
        try { Check-Indicators (ConvertFrom-Json $text.Substring(4)) } catch { }
        return
    }
    $msg = $null
    try { $msg = ConvertFrom-Json $text } catch { return }
    if ($null -eq $msg -or $null -eq $msg.data -or $null -eq $msg.arg) { return }
    $ch = $msg.arg.channel
    $now = Now-Ts
    foreach ($d in $msg.data) {
        switch ($ch) {
            'tickers' {
                $script:Price = To-Double $d.last
                $script:Open24 = To-Double $d.open24h
                if ($now - $script:LastPriceStore -ge 1) {
                    $script:LastPriceStore = $now
                    [void]$script:Prices.Add(@($now, $script:Price))
                    Prune-List $script:Prices 1800
                }
                if (Test-Throttle 'price' 1) { Check-Price; Check-Levels }
            }
            'open-interest' {
                $script:Oi = To-Double $d.oiCcy
                if ($now - $script:LastOiStore -ge 2) {
                    $script:LastOiStore = $now
                    [void]$script:Ois.Add(@($now, $script:Oi))
                    Prune-List $script:Ois 1800
                }
                if (Test-Throttle 'oi' 2) { Check-Oi }
            }
            'funding-rate' {
                $script:Funding = To-Double $d.fundingRate
                Check-Funding
            }
            'liquidation-orders' {
                if ($d.instId -eq 'BTC-USDT-SWAP' -and $null -ne $d.details) {
                    foreach ($det in $d.details) {
                        On-Liq $det.side (To-Double $det.sz) (To-Double $det.bkPx)
                    }
                    Prune-List $script:Liqs 1800
                }
            }
            'trades' {
                On-Trade $d.side (To-Double $d.sz) (To-Double $d.px)
                if (Test-Throttle 'cvd' 2) {
                    Prune-List $script:Trades 1800
                    Check-Cvd
                }
            }
            'books5' {
                if ($null -ne $script:Price -and $null -ne $d.bids -and $null -ne $d.asks) {
                    $bidSz = 0.0; $askSz = 0.0
                    foreach ($b in $d.bids) { $bidSz += To-Double $b[1] }
                    foreach ($a in $d.asks) { $askSz += To-Double $a[1] }
                    $script:BidUsd = $bidSz * 0.01 * $script:Price
                    $script:AskUsd = $askSz * 0.01 * $script:Price
                    if ($script:AskUsd -gt 0) {
                        $script:BookRatio = $script:BidUsd / $script:AskUsd
                        if (Test-Throttle 'book' 2) { Check-Book }
                    }
                }
            }
            'mark-price' {
                $script:Mark = To-Double $d.markPx
                if (Test-Throttle 'premium' 5) { Check-Premium }
            }
            'index-tickers' {
                $script:IndexPx = To-Double $d.idxPx
            }
        }
    }
}

# ---------------- 主循环 ----------------
$null = Start-Background $script:WsScript
$null = Start-Background $script:IndScript

$script:LastShownPrice = $null
$mainTimer = New-Object System.Windows.Forms.Timer
$mainTimer.Interval = 200
$mainTimer.Add_Tick({
    $msg = $null
    $n = 0
    while ($n -lt 400 -and $script:Queue.TryDequeue([ref]$msg)) {
        Process-Message $msg
        $n++
    }
    if ($null -ne $script:Price -and $script:Price -ne $script:LastShownPrice) {
        if ($null -ne $script:LastShownPrice) {
            if ($script:Price -gt $script:LastShownPrice) { $script:LblPrice.ForeColor = $script:ColUp }
            elseif ($script:Price -lt $script:LastShownPrice) { $script:LblPrice.ForeColor = $script:ColDown }
        }
        $script:LastShownPrice = $script:Price
        $script:LblPrice.Text = Fmt-Num $script:Price 0
        if ($null -ne $script:Open24 -and $script:Open24 -gt 0) {
            $chg = ($script:Price - $script:Open24) / $script:Open24 * 100
            $script:Lbl24.Text = '{0:+0.00;-0.00}%' -f $chg
            if ($chg -ge 0) { $script:Lbl24.ForeColor = $script:ColUp } else { $script:Lbl24.ForeColor = $script:ColDown }
        }
    }
    if (-not $script:Paused -and $script:Connected) { $script:LblDot.ForeColor = $script:ColUp }
    # 任务栏模式每5秒校准贴合位置并保持置顶（防任务栏盖住/分辨率变化）
    if ($script:Settings.BarMode -eq 'taskbar' -and (Test-Throttle 'barlayout' 5)) {
        Layout-Bar
        $script:Bar.TopMost = $true
    }
})
$mainTimer.Start()

[System.Windows.Forms.Application]::Run($script:Bar)
