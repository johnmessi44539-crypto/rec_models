$script:aiConfigPath=Join-Path $DataRoot 'ai-settings.json'
$script:aiInitializing=$true
try { $script:aiSaved=Read-Json $aiConfigPath $null } catch { $script:aiSaved=$null }

function Get-UiAiProvider { return [string]$ui.ApiProvider.SelectedItem.Tag }
function Get-AiLabel([string]$provider) { if ($provider -eq 'deepseek') { 'DeepSeek' } else { 'OpenAI' } }

function Update-AiProviderView {
    $provider=Get-UiAiProvider
    $label=Get-AiLabel $provider
    $ui.ApiKeyLabel.Text="$label API 密钥"
    $ui.AudioSettings.Visibility=if ($provider -eq 'openai') { 'Visible' } else { 'Collapsed' }
    $ui.ApiPrivacy.Text=if ($provider -eq 'deepseek') {
        'DeepSeek 处理你提交的聊天、消息和逐字稿文字；录音请先在腾讯会议获取转写。调用可能产生 API 费用。整理文件在本机进行。'
    } else { 'OpenAI 处理你提交的聊天、消息、转写文字和选中的录音，可能产生 API 费用。整理文件在本机进行。' }
    $saved=[IO.File]::Exists((Get-ApiSecretPath $DataRoot $provider))
    $ui.ApiKeySaved.Text=if ($saved) { '已为当前用户加密保存；密钥留空可继续使用。' } else { '尚未保存此服务的密钥。' }
}

function Get-UiAiCandidate([bool]$activate) {
    $provider=Get-UiAiProvider
    $key=$ui.ApiKey.Password.Trim()
    if (-not $key) { $key=Read-ApiSecret $DataRoot $provider }
    if (-not $key -and $apiSettings -and (Get-ApiProvider $apiSettings) -eq $provider) { $key=$apiKey }
    if (-not $key) { throw '请填写所选服务的 API 密钥。' }
    $chat=$ui.ChatModel.Text.Trim()
    if ($chat -notmatch '^[\w.:-]{1,120}$') { throw '请填写有效的模型名。' }
    $audio=if ($provider -eq 'openai') { $ui.AudioModel.Text.Trim() } else { '' }
    if ($provider -eq 'openai' -and $audio -notmatch '^[\w.:-]{1,120}$') { throw '请填写有效的语音转写模型名。' }
    return @{key=$key;settings=@{provider=$provider;chat=$chat;audio=$audio};remember=[bool]$ui.RememberApi.IsChecked;activate=$activate}
}

function Use-AiCandidate($candidate) {
    $settings=$candidate.settings
    $provider=Get-ApiProvider $settings
    if ($candidate.remember) { Save-ApiSecret $DataRoot $provider $candidate.key }
    else { Remove-ApiSecret $DataRoot $provider }
    $prefs=[pscustomobject]@{provider=$provider;chat=$settings.chat;audio=$settings.audio;enabled=[bool]$candidate.remember}
    Save-Json $aiConfigPath $prefs
    $script:aiSaved=$prefs
    $script:apiSettings=@{provider=$provider;chat=$settings.chat;audio=$settings.audio}
    $script:apiKey=[string]$candidate.key
    $chatLog.Clear()
    $ui.ApiKey.Clear()
    $ui.Mode.Text=(Get-AiLabel $provider)+' · 在线'
    Update-AiProviderView
}

function Start-AiConnection([bool]$activate) {
    if ($pending) { return }
    $candidate=Get-UiAiCandidate $activate
    $ui.ApiConnection.Text='正在验证所选服务、密钥与模型……'
    Start-Work 'apiConnect' $candidate $ui.ApiConnection.Text
    $script:pending.aiCandidate=$candidate
}

function Stop-AiMode {
    $script:apiKey=''; $script:apiSettings=$null
    $chatLog.Clear(); $ui.ApiKey.Clear()
    if ($aiSaved) { $aiSaved.enabled=$false; Save-Json $aiConfigPath $aiSaved }
    $ui.Mode.Text='离线体验'
    $ui.ApiConnection.Text='已切回离线体验；保存的密钥可通过「连接并启用」再次使用。'
    Set-Status '已切回离线体验。'
}

function Forget-AiKey {
    $provider=Get-UiAiProvider
    if ($apiSettings -and (Get-ApiProvider $apiSettings) -eq $provider) { Stop-AiMode }
    Remove-ApiSecret $DataRoot $provider
    $ui.ApiKey.Clear()
    $ui.ApiConnection.Text=(Get-AiLabel $provider)+' 的本机密钥已删除。'
    Update-AiProviderView
}

if ($aiSaved -and $aiSaved.provider -in 'deepseek','openai') {
    $ui.ApiProvider.SelectedIndex=if ($aiSaved.provider -eq 'deepseek') { 0 } else { 1 }
    if ($aiSaved.chat) { $ui.ChatModel.Text=$aiSaved.chat }
    if ($aiSaved.audio) { $ui.AudioModel.Text=$aiSaved.audio }
    if ($aiSaved.enabled) {
        try {
            $savedKey=Read-ApiSecret $DataRoot $aiSaved.provider
            if ($savedKey) {
                $script:apiKey=$savedKey
                $script:apiSettings=@{provider=$aiSaved.provider;chat=$aiSaved.chat;audio=$aiSaved.audio}
                $ui.Mode.Text=(Get-AiLabel $aiSaved.provider)+' · 在线'
                $ui.ApiConnection.Text='已恢复加密保存的 '+(Get-AiLabel $aiSaved.provider)+' 配置，可直接聊天或测试连接。'
            }
        } catch { $ui.ApiConnection.Text='保存的密钥无法在此 Windows 用户下读取，请重新填写。' }
    }
}
Update-AiProviderView
$script:aiInitializing=$false
$ui.ApiProvider.Add_SelectionChanged({
    if ($aiInitializing) { return }
    $ui.ApiKey.Clear()
    $provider=Get-UiAiProvider
    $ui.ChatModel.Text=if ($aiSaved -and $aiSaved.provider -eq $provider) { $aiSaved.chat } elseif ($provider -eq 'deepseek') { 'deepseek-flash' } else { 'gpt-6-luna' }
    Update-AiProviderView
})
