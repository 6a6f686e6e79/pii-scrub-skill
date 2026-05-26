# Test suite for pii-scrub contribution.
# Verifies scrub.ps1 and scrub.py produce identical sanitized output
# across a battery of pattern types and edge cases.
#
# This file is NOT part of the PR; it stays one level above skills/pii-scrub/.

$ErrorActionPreference = 'Stop'
# test-suite.ps1 lives in tests/; the skill is at ../skills/pii-scrub/
$SkillDir = Resolve-Path (Join-Path $PSScriptRoot '..\skills\pii-scrub')
$PS1 = "$SkillDir\scripts\scrub.ps1"
$PY  = "$SkillDir\scripts\scrub.py"
$PyExe = if (Get-Command python -ErrorAction SilentlyContinue) { 'python' }
         elseif (Get-Command python3 -ErrorAction SilentlyContinue) { 'python3' }
         else { $null }
if (-not $PyExe) { Write-Warning "python not on PATH; will skip .py tests" }

$testDir = "$env:TEMP\pii-scrub-tests"
if (Test-Path $testDir) { Remove-Item $testDir -Recurse -Force }
New-Item -ItemType Directory -Path $testDir | Out-Null

$utf8NoBom = [System.Text.UTF8Encoding]::new($false)

$pass = 0
$fail = 0
$failureDetails = [System.Collections.Generic.List[string]]::new()

function Write-TestFile {
    param([string]$Path, [string]$Content)
    # Bypass Set-Content entirely; write raw UTF-8 no-BOM bytes.
    [System.IO.File]::WriteAllText($Path, $Content, $utf8NoBom)
}

function Read-TestFile {
    param([string]$Path)
    if (-not (Test-Path -LiteralPath $Path)) { return '' }
    return [System.IO.File]::ReadAllText($Path, $utf8NoBom)
}

function Invoke-Test {
    param(
        [string]$Name,
        [string]$InputText,
        [string]$Expected,
        [hashtable]$Subs = @{},
        [hashtable]$SubsRegex = @{},
        [switch]$AuditOnly,
        [switch]$ExpectExitNonZero
    )

    $tmpPs = Join-Path $testDir "ps1-$([Guid]::NewGuid()).txt"
    $tmpPy = Join-Path $testDir "py-$([Guid]::NewGuid()).txt"

    Write-TestFile -Path $tmpPs -Content $InputText
    if ($PyExe) { Write-TestFile -Path $tmpPy -Content $InputText }

    # === Run scrub.ps1 (direct invocation, no splat) ===
    $exitPs = 0
    try {
        if ($AuditOnly) {
            if ($Subs.Count -gt 0 -and $SubsRegex.Count -gt 0) {
                & $PS1 -Files @($tmpPs) -Substitutions $Subs -SubstitutionsRegex $SubsRegex -AuditOnly 2>&1 | Out-Null
            } elseif ($Subs.Count -gt 0) {
                & $PS1 -Files @($tmpPs) -Substitutions $Subs -AuditOnly 2>&1 | Out-Null
            } elseif ($SubsRegex.Count -gt 0) {
                & $PS1 -Files @($tmpPs) -SubstitutionsRegex $SubsRegex -AuditOnly 2>&1 | Out-Null
            } else {
                & $PS1 -Files @($tmpPs) -AuditOnly 2>&1 | Out-Null
            }
        } else {
            if ($Subs.Count -gt 0 -and $SubsRegex.Count -gt 0) {
                & $PS1 -Files @($tmpPs) -Substitutions $Subs -SubstitutionsRegex $SubsRegex 2>&1 | Out-Null
            } elseif ($Subs.Count -gt 0) {
                & $PS1 -Files @($tmpPs) -Substitutions $Subs 2>&1 | Out-Null
            } elseif ($SubsRegex.Count -gt 0) {
                & $PS1 -Files @($tmpPs) -SubstitutionsRegex $SubsRegex 2>&1 | Out-Null
            } else {
                & $PS1 -Files @($tmpPs) 2>&1 | Out-Null
            }
        }
        $exitPs = $LASTEXITCODE
    } catch {
        $exitPs = 1
    }
    $actualPs = Read-TestFile -Path $tmpPs

    $okPs1 = if ($ExpectExitNonZero) {
        ($exitPs -ne 0) -and ($actualPs -eq $Expected)
    } else {
        ($exitPs -eq 0) -and ($actualPs -eq $Expected)
    }
    if (-not $okPs1) {
        $failureDetails.Add("  PS1 FAIL: $Name`n    exit=$exitPs (expected $(if($ExpectExitNonZero){'non-zero'}else{'zero'}))`n    expected=$($Expected -replace "`r`n",'\n' -replace "`n",'\n')`n    actual  =$($actualPs -replace "`r`n",'\n' -replace "`n",'\n')")
    }

    # === Run scrub.py ===
    $okPy = $true
    if ($PyExe) {
        $pyArgs = [System.Collections.Generic.List[string]]::new()
        $pyArgs.Add($PY)
        $pyArgs.Add('--files'); $pyArgs.Add($tmpPy)
        foreach ($k in $Subs.Keys) { $pyArgs.Add('--sub'); $pyArgs.Add("$k=$($Subs[$k])") }
        foreach ($k in $SubsRegex.Keys) { $pyArgs.Add('--sub-regex'); $pyArgs.Add("$k=$($SubsRegex[$k])") }
        if ($AuditOnly) { $pyArgs.Add('--audit-only') }

        & $PyExe @pyArgs 2>&1 | Out-Null
        $exitPy = $LASTEXITCODE
        $actualPy = Read-TestFile -Path $tmpPy

        $okPy = if ($ExpectExitNonZero) {
            ($exitPy -ne 0) -and ($actualPy -eq $Expected)
        } else {
            ($exitPy -eq 0) -and ($actualPy -eq $Expected)
        }
        if (-not $okPy) {
            $failureDetails.Add("  PY FAIL: $Name`n    exit=$exitPy (expected $(if($ExpectExitNonZero){'non-zero'}else{'zero'}))`n    expected=$($Expected -replace "`r`n",'\n' -replace "`n",'\n')`n    actual  =$($actualPy -replace "`r`n",'\n' -replace "`n",'\n')")
        }
    }

    if ($okPs1 -and $okPy) {
        $script:pass++
        $ps1Mark = '✓'; $pyMark = if ($PyExe) {'✓'} else {'-'}
        Write-Host "  PS1 $ps1Mark  PY $pyMark  $Name"
    } else {
        $script:fail++
        $ps1Mark = if ($okPs1) {'✓'} else {'✗'}
        $pyMark  = if ($PyExe) { if ($okPy) {'✓'} else {'✗'} } else {'-'}
        Write-Host "  PS1 $ps1Mark  PY $pyMark  $Name" -ForegroundColor Red
    }
}

Write-Host ""
Write-Host "Running test suite..."
Write-Host ""

# --- Single-pattern tests ---
Invoke-Test -Name "username (literal sub)" `
    -InputText "User: alice signed in" `
    -Expected  "User: <user> signed in" `
    -Subs      @{ 'alice' = '<user>' }

Invoke-Test -Name "username (case-insensitive)" `
    -InputText "ALICE and Alice and alice" `
    -Expected  "<user> and <user> and <user>" `
    -Subs      @{ 'alice' = '<user>' }

Invoke-Test -Name "full UUID" `
    -InputText "id=12345678-90ab-cdef-1234-567890abcdef done" `
    -Expected  "id=<session-id> done"

Invoke-Test -Name "IPv4" `
    -InputText "from 10.0.0.1 to 192.168.1.250" `
    -Expected  "from <ip> to <ip>"

Invoke-Test -Name "IPv6 strict (full form)" `
    -InputText "addr 2001:0db8:85a3:0000:0000:8a2e:0370:7334" `
    -Expected  "addr <ipv6>"

Invoke-Test -Name "IPv6 compressed (leading segments)" `
    -InputText "addr 2001:db8::1 and fe80::1" `
    -Expected  "addr <ipv6> and <ipv6>"

Invoke-Test -Name "timestamp NOT matched as IPv6" `
    -InputText "at 22:14:53 something happened" `
    -Expected  "at 22:14:53 something happened"

Invoke-Test -Name "email" `
    -InputText "contact someone@example.com or tag+x@example.co.uk" `
    -Expected  "contact <email> or <email>"

Invoke-Test -Name "anthropic API key -> <credential>" `
    -InputText "key=sk-ant-api03-XYZabcDEFghi_jkl-mnop-1234567890" `
    -Expected  "key=<credential>"

Invoke-Test -Name "GitHub PAT -> <credential>" `
    -InputText "GITHUB_TOKEN=ghp_abcdefghijklmnopqrst1234" `
    -Expected  "GITHUB_TOKEN=<credential>"

Invoke-Test -Name "AWS access key -> <credential>" `
    -InputText "AWS_KEY=AKIAIOSFODNN7EXAMPLE" `
    -Expected  "AWS_KEY=<credential>"

Invoke-Test -Name "OpenAI API key -> <credential>" `
    -InputText "key=sk-abcdefghijklmnopqrstuvwx" `
    -Expected  "key=<credential>"

Invoke-Test -Name "Anthropic key still redacted to <credential> (regression for the openai pattern's negative-lookahead refactor)" `
    -InputText "key=sk-ant-api03-XYZabcDEFghi_jkl-mnop-1234567890" `
    -Expected  "key=<credential>"

Invoke-Test -Name "JWT-shaped token -> <credential>" `
    -InputText "Bearer eyJhbGciOiJIUzI1NiJ9.eyJzdWIiOiIxMjM0NSJ9.SflKxwRJSMeKKF2QT4fwpMeJf36POk6yJV_adQssw5c" `
    -Expected  "Bearer <credential>"

Invoke-Test -Name "generic bearer/secret (password=...)" `
    -InputText "password=supersecret_value_1234abc" `
    -Expected  "password=<credential>"

Invoke-Test -Name "generic bearer/secret (api_key: ...) preserves colon separator" `
    -InputText "api_key: my_actual_secret_value_here_1234" `
    -Expected  "api_key: <credential>"

Invoke-Test -Name "generic bearer/secret (YAML-style with quotes preserves colon)" `
    -InputText 'password: "secret_value_for_yaml_123456"' `
    -Expected  'password: <credential>'

Invoke-Test -Name "phone (US shape, dashes)" `
    -InputText "call 555-867-5309 today" `
    -Expected  "call <phone> today"

Invoke-Test -Name "phone (US shape, parens)" `
    -InputText "call (555) 867-5309 today" `
    -Expected  "call <phone> today"

Invoke-Test -Name "phone (US shape, +1 country code)" `
    -InputText "call +1 555-867-5309 today" `
    -Expected  "call <phone> today"

Invoke-Test -Name "US SSN -> <ssn>" `
    -InputText "SSN: 123-45-6789 on file" `
    -Expected  "SSN: <ssn> on file"

Invoke-Test -Name "credit card (spaces) -> <credit-card>" `
    -InputText "card: 4111 1111 1111 1111 expires soon" `
    -Expected  "card: <credit-card> expires soon"

Invoke-Test -Name "credit card (dashes) -> <credit-card>" `
    -InputText "card: 4111-1111-1111-1111 expires soon" `
    -Expected  "card: <credit-card> expires soon"

Invoke-Test -Name "no matches (file unchanged)" `
    -InputText "nothing to redact here, just plain text." `
    -Expected  "nothing to redact here, just plain text."

# --- Word-boundary regex sub ---
Invoke-Test -Name "word-bounded regex sub" `
    -InputText "Some shorttoken text. Also longshorttokenword." `
    -Expected  "Some <redacted> text. Also longshorttokenword." `
    -SubsRegex @{ '\bshorttoken\b' = '<redacted>' }

# --- Regex sub with `=` inside the pattern (rsplit parsing on Py side) ---
# Verifies scrub.py's parse_kv uses rsplit so KEY=VALUE strings with `=` in
# the KEY parse correctly. On PS side, hashtables are explicit so this case
# is exercised end-to-end on Python and as a no-op on PowerShell.
Invoke-Test -Name "regex sub with `=` in pattern (rsplit-on-last-equals parsing)" `
    -InputText "key=match this and not that" `
    -Expected  "<x> and not that" `
    -SubsRegex @{ 'key=match this' = '<x>' }

# --- $$-escape test (literal $N in replacement, cross-engine) ---
# PowerShell's `-replace` and scrub.py's translator both treat `$$` as the
# escape for a literal `$`. So `team $$1 ops` should yield `team $1 ops`.
Invoke-Test -Name "escaped dollar sign in replacement (literal `$N output)" `
    -InputText "price acme widget" `
    -Expected  "price team `$1 ops widget" `
    -Subs      @{ 'acme' = 'team $$1 ops' }

# --- Unescaped $N in literal-sub replacement -> preserved as literal ---
# Literal-sub regex has no capture groups (re.escape(key)). PowerShell's
# -replace preserves $N as literal $N when group N doesn't exist (verified
# empirically). scrub.py matches this via _translate_replacement_for_literal,
# which leaves $N alone (Python re.sub treats $ as non-metachar so $1 passes
# through as literal). Without the literal-sub translator, Python would crash
# with re.error: invalid group reference.
Invoke-Test -Name "literal sub with unescaped `$N in replacement -> preserved as literal" `
    -InputText "foo acme bar" `
    -Expected  "foo team `$1 ops bar" `
    -Subs      @{ 'acme' = 'team $1 ops' }

# --- $0 in literal-sub replacement -> whole match (cross-engine) ---
# PowerShell -replace treats $0 as the whole match even in literal subs.
# scrub.py's _translate_replacement_for_literal converts $0 to Python's
# \g<0> for the same effect.
# ExpectExitNonZero because the substituted output (wrapped(acme)) still
# contains the literal key 'acme', which the audit pass correctly flags as
# an unscrubbed context-literal hit. The substitution itself worked; the
# audit complaint is an artifact of $0 echoing the matched text by design.
Invoke-Test -Name "literal sub with `$0 in replacement -> whole match" `
    -InputText "foo acme bar" `
    -Expected  "foo wrapped(acme) bar" `
    -Subs      @{ 'acme' = 'wrapped($0)' } `
    -ExpectExitNonZero

# --- Multi-pattern test ---
Invoke-Test -Name "multiple patterns at once" `
    -InputText "User: alice on host lab-host UUID 12345678-90ab-cdef-1234-567890abcdef IP 192.168.1.42 IPv6 2001:db8::1 Email someone@example.com" `
    -Expected  "User: <user> on host <hostname> UUID <session-id> IP <ip> IPv6 <ipv6> Email <email>" `
    -Subs      @{ 'alice' = '<user>'; 'lab-host' = '<hostname>' }

# --- Audit-only mode: file is NOT modified; exit non-zero because patterns remain ---
Invoke-Test -Name "audit-only does NOT modify file" `
    -InputText "User: alice at 10.0.0.1" `
    -Expected  "User: alice at 10.0.0.1" `
    -Subs      @{ 'alice' = '<user>' } `
    -AuditOnly `
    -ExpectExitNonZero

# --- UTF-16 LE file is NOT silently certified CLEAN ---
# PowerShell on Windows emits UTF-16 LE by default for Out-File, >, and most
# Export-* cmdlets. Captured PS session logs land here. Pre-v5 behavior:
# scrub silently skipped (binary heuristic) AND verdict said CLEAN. That's
# unsafe. New behavior: skipped files force non-zero exit and the verdict
# explicitly says "Cannot certify CLEAN" listing the skipped files.
# This test is run outside the Invoke-Test framework so we can write the
# file as raw UTF-16 LE bytes.
Write-Host "  RUNNING: UTF-16 LE file -> non-CLEAN verdict"
$utf16Dir = "$env:TEMP\pii-scrub-utf16-test"
if (Test-Path $utf16Dir) { Remove-Item $utf16Dir -Recurse -Force }
New-Item -ItemType Directory -Path $utf16Dir | Out-Null
$utf16File = Join-Path $utf16Dir "log.txt"
[System.IO.File]::WriteAllText($utf16File, "User alice from 10.0.0.1`r`n", [System.Text.UnicodeEncoding]::new($false, $true))

$ps1ok = $false
try {
    # Need *>&1 to capture Write-Host (Information stream), not just 2>&1 (errors).
    $psOutput = (& $PS1 -Files @($utf16File) -Substitutions @{ 'alice' = '<user>' } *>&1 | Out-String)
    $exitPs = $LASTEXITCODE
    if ($exitPs -ne 0 -and ($psOutput -match 'Cannot certify CLEAN' -or $psOutput -match 'skipped')) {
        $ps1ok = $true
    }
} catch { }

$pyok = $true
if ($PyExe) {
    $pyok = $false
    # Re-write file because PS run may have left it untouched (which is fine)
    [System.IO.File]::WriteAllText($utf16File, "User alice from 10.0.0.1`r`n", [System.Text.UnicodeEncoding]::new($false, $true))
    try {
        $pyOutput = (& $PyExe $PY --files $utf16File --sub "alice=<user>" 2>&1) -join "`n"
        $exitPy = $LASTEXITCODE
        if ($exitPy -ne 0 -and ($pyOutput -match 'Cannot certify CLEAN' -or $pyOutput -match 'skipped')) {
            $pyok = $true
        }
    } catch { }
}

if ($ps1ok -and $pyok) {
    $script:pass++
    Write-Host "  PS1 ✓  PY $(if ($PyExe) {'✓'} else {'-'})  UTF-16 LE file -> non-CLEAN verdict"
} else {
    $script:fail++
    $ps1Mark = if ($ps1ok) {'✓'} else {'✗'}
    $pyMark  = if ($PyExe) { if ($pyok) {'✓'} else {'✗'} } else {'-'}
    Write-Host "  PS1 $ps1Mark  PY $pyMark  UTF-16 LE file -> non-CLEAN verdict" -ForegroundColor Red
    if (-not $ps1ok) { $script:failureDetails.Add("  PS1 FAIL: UTF-16 test`n    exit=$exitPs`n    output: $psOutput") }
    if ($PyExe -and -not $pyok) { $script:failureDetails.Add("  PY FAIL: UTF-16 test`n    exit=$exitPy`n    output: $pyOutput") }
}

Remove-Item $utf16Dir -Recurse -Force -ErrorAction SilentlyContinue

# --- JSON-quoted key: "api_key": "value" (v6.a fix) ---
# The generic-bearer-secret pattern now captures an optional closing quote on the
# key name ($2) so JSON-style "api_key": "secret" is matched. The leading `"` before
# the key is NOT part of the match and stays in place; $2 re-emits the closing `"`.
Invoke-Test -Name 'generic bearer/secret (JSON-quoted key: "api_key": "value")' `
    -InputText '"api_key": "secret_value_1234567890"' `
    -Expected  '"api_key": <credential>'

# --- Literal sub with `=` in replacement value (d.7 fix, Python side) ---
# --sub splits at the FIRST `=`, so the replacement value can contain `=`.
# For @{ 'myhost' = 'server=01' }, the Py invocation is: --sub 'myhost=server=01'
# split("=", 1) -> key='myhost', value='server=01'. Previously rsplit gave key='myhost=server', value='01'.
Invoke-Test -Name "literal sub with '=' in replacement value (split-on-first-equals)" `
    -InputText "myhost connected to upstream" `
    -Expected  "server=01 connected to upstream" `
    -Subs      @{ 'myhost' = 'server=01' }

# --- Empty file: skip reason is "empty file" not "binary or non-UTF-8" (d.8 fix) ---
Write-Host "  RUNNING: empty file -> 'empty file' skip reason (not 'binary')"
$emptyDir = "$env:TEMP\pii-scrub-empty-test"
if (Test-Path $emptyDir) { Remove-Item $emptyDir -Recurse -Force }
New-Item -ItemType Directory -Path $emptyDir | Out-Null
$emptyFile = Join-Path $emptyDir "empty.txt"
[System.IO.File]::WriteAllBytes($emptyFile, @())  # truly 0-byte file

$emptyPs1ok = $false
try {
    $psEmptyOut = (& $PS1 -Files @($emptyFile) *>&1 | Out-String)
    $exitEmptyPs = $LASTEXITCODE
    if ($exitEmptyPs -ne 0 -and $psEmptyOut -match 'empty file') {
        $emptyPs1ok = $true
    }
} catch { }

$emptyPyok = $true
if ($PyExe) {
    $emptyPyok = $false
    try {
        $pyEmptyOut = (& $PyExe $PY --files $emptyFile 2>&1) -join "`n"
        $exitEmptyPy = $LASTEXITCODE
        if ($exitEmptyPy -ne 0 -and $pyEmptyOut -match 'empty file') {
            $emptyPyok = $true
        }
    } catch { }
}

if ($emptyPs1ok -and $emptyPyok) {
    $script:pass++
    Write-Host "  PS1 ✓  PY $(if ($PyExe) {'✓'} else {'-'})  empty file -> 'empty file' skip reason"
} else {
    $script:fail++
    $ps1Mark = if ($emptyPs1ok) {'✓'} else {'✗'}
    $pyMark  = if ($PyExe) { if ($emptyPyok) {'✓'} else {'✗'} } else {'-'}
    Write-Host "  PS1 $ps1Mark  PY $pyMark  empty file -> 'empty file' skip reason" -ForegroundColor Red
    if (-not $emptyPs1ok) { $script:failureDetails.Add("  PS1 FAIL: empty file test`n    exit=$exitEmptyPs`n    output: $psEmptyOut") }
    if ($PyExe -and -not $emptyPyok) { $script:failureDetails.Add("  PY FAIL: empty file test`n    exit=$exitEmptyPy`n    output: $pyEmptyOut") }
}

Remove-Item $emptyDir -Recurse -Force -ErrorAction SilentlyContinue

# --- ENCRYPTED private key header is caught by audit-only (v7.a fix) ---
# OpenSSL's default genpkey | pkcs8 -topk8 output uses this header. Before the fix,
# the pattern only matched RSA/EC/OPENSSH/PGP/DSA — ENCRYPTED was missing.
Invoke-Test -Name "ENCRYPTED private key header flagged by audit-only" `
    -InputText "some text`n-----BEGIN ENCRYPTED PRIVATE KEY-----`nmore text" `
    -Expected  "some text`n-----BEGIN ENCRYPTED PRIVATE KEY-----`nmore text" `
    -AuditOnly `
    -ExpectExitNonZero

# --- Empty key in -Substitutions emits warning and leaves file unchanged (v7.b fix) ---
# Before the fix, an empty key caused re.escape('') = '' and -replace '(?i)','...' matched
# every character position, exploding the file to 275+ hits. Now guarded with a warning.
Invoke-Test -Name "empty key in -Substitutions -> warning, file unchanged" `
    -InputText "foo bar baz" `
    -Expected  "foo bar baz" `
    -Subs      @{ '' = '<redacted>' }

Write-Host ""
Write-Host "=== summary ==="
Write-Host "  passed: $pass"
Write-Host "  failed: $fail" -ForegroundColor $(if ($fail -eq 0) { 'Green' } else { 'Red' })
if ($failureDetails.Count -gt 0) {
    Write-Host ""
    Write-Host "FAILURES:" -ForegroundColor Red
    $failureDetails | ForEach-Object { Write-Host $_ }
}

Remove-Item $testDir -Recurse -Force
if ($fail -gt 0) { exit 1 }
exit 0
