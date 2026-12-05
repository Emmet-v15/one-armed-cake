<#
one-armed-cake's commands in one place: .\one-armed-cake.ps1 <command> [args]. Alone, or with help, it lists them; -WhatIf prints what a command would run.
#>
[CmdletBinding(SupportsShouldProcess, PositionalBinding = $false)]
param(
    [Parameter(Position = 0)][string]$Command = 'help',
    [Parameter(ValueFromRemainingArguments)][string[]]$Rest = @()
)
$ErrorActionPreference = 'Stop'
$root = $PSScriptRoot
$bash = Join-Path $env:ProgramFiles 'Git\bin\bash.exe' # Git Bash: `bash` on PATH is WSL's
$box = 'homenet' # the Pi, an ssh alias (192.168.1.2)
$confirmed = $PSBoundParameters.ContainsKey('Confirm') -and [bool]$PSBoundParameters['Confirm']

# Repo file -> where install.sh puts it on the box.
$installed = [ordered]@{
    'router/router-shaper'         = '/usr/local/sbin/router-shaper'
    'router/router-shaper.service' = '/etc/systemd/system/router-shaper.service'
    'router/sysctl-router.conf'    = '/etc/sysctl.d/90-one-armed-cake.conf'
    'router/journald-volatile.conf' = '/etc/systemd/journald.conf.d/10-volatile.conf'
    'dashboard/server.ts'          = '/opt/netmon/server.ts'
    'dashboard/index.html'         = '/opt/netmon/index.html'
    'dashboard/netmon.service'     = '/etc/systemd/system/netmon.service'
    'relay/netmon-tunnel.service'  = '/etc/systemd/system/netmon-tunnel.service'
}

# Runs one check quietly: prints "ok" or "FAIL" with the tool's output, and returns whether it passed.
function Invoke-Check([string]$Name, [scriptblock]$Run) {
    if ($WhatIfPreference) { Write-Host "What if: $Name"; return $true }
    $global:LASTEXITCODE = 0
    $out = & $Run 2>&1
    if ($LASTEXITCODE) { Write-Host "FAIL  $Name"; $out | ForEach-Object { Write-Host "      $_" }; return $false }
    Write-Host "ok    $Name"
    return $true
}

# What ci.yml ran, locally: shell syntax and ShellCheck, Python compile, tables from data/, the Bun bundles.
function Test-Repo {
    $tmp = Join-Path ([IO.Path]::GetTempPath()) "one-armed-cake-test-$PID"
    $ok = $true
    Push-Location $root
    try {
        $ok = (Invoke-Check 'shell syntax (bash -n)' { & $bash -n install.sh router/router-shaper }) -and $ok
        if (Get-Command shellcheck -ErrorAction SilentlyContinue) {
            $ok = (Invoke-Check 'shellcheck -S error' { shellcheck -S error install.sh router/router-shaper }) -and $ok
        } else { Write-Host 'skip  shellcheck: not installed' }
        # compile() checks syntax without writing __pycache__.
        $py = @((Get-ChildItem tools/*.py, echo/*.py).FullName)
        $ok = (Invoke-Check 'python compile' {
            python -c "import sys`nfor f in sys.argv[1:]: compile(open(f, encoding='utf-8').read(), f, 'exec')" @py
        }) -and $ok
        # analyze.py rewrites paper/figures too, so it runs on a copy and only the text outputs are compared.
        $ok = (Invoke-Check 'tables regenerate from data/' {
            New-Item -ItemType Directory -Force "$tmp/tools", "$tmp/paper/figures" | Out-Null
            Copy-Item tools/analyze.py "$tmp/tools/"
            Copy-Item -Recurse data "$tmp/"
            python "$tmp/tools/analyze.py" | Out-Null
            if ($LASTEXITCODE) { return }
            git -c core.safecrlf=false diff --no-index --exit-code -- paper/generated "$tmp/paper/generated"
        }) -and $ok
        if (Get-Command bun -ErrorAction SilentlyContinue) {
            $ok = (Invoke-Check 'dashboard bundles' { bun build dashboard/server.ts --target=bun --outdir="$tmp/bun-dash" }) -and $ok
            $ok = (Invoke-Check 'relay bundles' { bun build relay/relay.ts --target=bun --outdir="$tmp/bun-relay" }) -and $ok
        } else { Write-Host 'skip  bun bundles: bun not installed' }
    } finally {
        Pop-Location
        Remove-Item -Recurse -Force $tmp -ErrorAction SilentlyContinue
    }
    if (-not $ok) { exit 1 }
}

# Read-only: services, profile, CAKE stats, and whether the box runs this checkout's files.
function Show-Status {
    $remote = @(
        'systemctl is-active router-shaper netmon netmon-tunnel dnsmasq | paste -sd" " | sed "s/^/services (shaper netmon tunnel dnsmasq): /"'
        'grep -E "^(PROFILE|FAIRNESS|GAME_PRIORITY|GAME_RELAY|PORT_FORWARDS)=" /etc/router-shaper.conf'
        '/usr/local/sbin/router-shaper status'
        "echo '== installed files'"
        "sha256sum $($installed.Values -join ' ') 2>&1"
    ) -join '; '
    if ($WhatIfPreference) { "What if: ssh $box '$remote'"; return }
    $lines = ssh -o BatchMode=yes -o ConnectTimeout=10 $box $remote
    if ($LASTEXITCODE) { "ssh $box failed"; exit 1 }
    $sums = @{}
    foreach ($line in $lines) {
        if ($line -match '^([0-9a-f]{64})\s+(\S+)$') { $sums[$Matches[2]] = $Matches[1] } else { $line }
    }
    foreach ($file in $installed.Keys) {
        $path = $installed[$file]
        $mine = (Get-FileHash -Algorithm SHA256 (Join-Path $root $file)).Hash.ToLower()
        $state = if (-not $sums.ContainsKey($path)) { 'missing' } elseif ($sums[$path] -eq $mine) { 'same' } else { 'DIFFERS' }
        '  {0,-8} {1}' -f $state, $path
    }
    "(same/DIFFERS: against this checkout. Logs: ssh $box journalctl -u router-shaper -u netmon -n 50)"
}

# install.sh on the box from a copy of HEAD in /tmp (tmpfs). Changes the live network: needs the owner's word.
function Invoke-Deploy {
    $remote = "rm -rf /tmp/one-armed-cake && mkdir /tmp/one-armed-cake && tar -x -C /tmp/one-armed-cake && sudo /tmp/one-armed-cake/install.sh $($Rest -join ' ')"
    if ($WhatIfPreference) { "What if: git archive HEAD | ssh $box '$remote'"; return }
    Write-Warning ("This reinstalls the live router that the whole house's internet goes through, " +
        "from HEAD ($(git -C $root rev-parse --short HEAD)). It replaces files that differ on the box: " +
        ".\one-armed-cake.ps1 status shows which. Only with the owner's word.")
    if (-not $confirmed) {
        Write-Host 'Not deployed. Run it again with -Confirm to go ahead.'
        exit 1
    }
    if (-not $PSCmdlet.ShouldProcess($box, "install.sh from HEAD")) { return }
    # Git Bash pipes the tar's bytes untouched.
    Push-Location $root
    try {
        & $bash -c 'git archive --format=tar HEAD | ssh "$1" "$2"' one-armed-cake $box $remote
        if ($LASTEXITCODE) { exit $LASTEXITCODE }
    } finally { Pop-Location }
}

$commands = [ordered]@{
    test   = @{ Help = 'the quick gate, local and quiet: shell syntax, ShellCheck if installed, Python compile, tables from data/, Bun bundles'
                Run  = { Test-Repo } }
    status = @{ Help = "the box, read-only over ssh $box`: services, profile, CAKE stats, installed files vs this checkout"
                Run  = { Show-Status } }
    deploy = @{ Help = "install.sh on the box from HEAD (args go to it, e.g. --dry-run); live network, needs -Confirm and the owner's word"
                Run  = { Invoke-Deploy } }
}

if ($Command -in 'help', '-h', '--help', '/?') {
    'one-armed-cake: .\one-armed-cake.ps1 <command> [args]   (-WhatIf: show what it would run)'
    foreach ($name in $commands.Keys) { '  {0,-8} {1}' -f $name, $commands[$name].Help }
    return
}
if (-not $commands.Contains($Command)) {
    Write-Host "one-armed-cake: no command '$Command'; .\one-armed-cake.ps1 lists them"
    exit 1
}
& $commands[$Command].Run
