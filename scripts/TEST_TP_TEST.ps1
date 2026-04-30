# ================================================================
# GameNight - Script de deploiement et validation (Windows, sans Maven)
# Usage : powershell -ExecutionPolicy Bypass -File scripts\run-simon.ps1
# ================================================================

$ROOT = Split-Path -Parent $PSScriptRoot
$score = 0
$total = 0

function Title($msg) {
    Write-Host ""
    Write-Host "========================================" -ForegroundColor Cyan
    Write-Host "  $msg" -ForegroundColor Cyan
    Write-Host "========================================" -ForegroundColor Cyan
}
function Ok($msg)   { Write-Host "  [OK] $msg" -ForegroundColor Green }
function Fail($msg) { Write-Host "  [ERREUR] $msg" -ForegroundColor Red }
function Info($msg) { Write-Host "  [INFO] $msg" -ForegroundColor Yellow }
function Step($msg) { Write-Host "" ; Write-Host "  >> $msg" -ForegroundColor White }

function Wait-PodReady($label, $maxSeconds) {
    $elapsed = 0
    while ($elapsed -lt $maxSeconds) {
        $status = kubectl get pods -n gamenight -l "app=$label" --no-headers 2>&1
        if ($status -match "1/1\s+Running") { return $true }
        Start-Sleep -Seconds 5
        $elapsed += 5
    }
    return $false
}

function Test-Ep($label, $url, $method = "GET", $body = $null, $field = $null, $expected = $null) {
    $script:total++
    try {
        if ($method -eq "POST") {
            $r = Invoke-RestMethod -Method POST -Uri $url -ContentType "application/json" -Body $body -TimeoutSec 15
        } else {
            $r = Invoke-RestMethod -Uri $url -TimeoutSec 15
        }
        if ($field -and $expected) {
            $actual = $r.$field
            if ("$actual" -eq "$expected") { Ok "$label => $field=$actual"; $script:score++ }
            else { Fail "$label => attendu $field=$expected, obtenu '$actual'" }
        } else { Ok "$label => OK"; $script:score++ }
        return $r
    } catch { Fail "$label => $($_.Exception.Message)"; return $null }
}

# ── ETAPE 0 : Prerequis ─────────────────────────────────────────
Title "ETAPE 0 - Verification des prerequis"

Step "Docker..."
docker info 2>&1 | Out-Null
if ($LASTEXITCODE -eq 0) { Ok "Docker actif" } else { Fail "Docker non demarre"; exit 1 }

Step "kubectl..."
kubectl version --client 2>&1 | Out-Null
if ($LASTEXITCODE -eq 0) { Ok "kubectl detecte" } else { Fail "kubectl non trouve"; exit 1 }

Step "Cluster Kubernetes..."
kubectl cluster-info 2>&1 | Out-Null
if ($LASTEXITCODE -eq 0) { Ok "Cluster accessible" } else { Fail "Cluster inaccessible - activez Kubernetes dans Docker Desktop"; exit 1 }

Step "Images Docker..."
$images = @("eureka-server:1.0","api-gateway:1.0","party-service:1.0","player-service:1.0","stats-service:1.0")
$allOk = $true
foreach ($img in $images) {
    docker image inspect $img 2>&1 | Out-Null
    if ($LASTEXITCODE -eq 0) { Ok "Image $img presente" }
    else { Fail "Image $img manquante"; $allOk = $false }
}
if (-not $allOk) {
    Info "Images manquantes - lancement docker compose up --build..."
    Push-Location $ROOT
    docker compose up -d --build
    Pop-Location
    Info "Attente 30s..."
    Start-Sleep -Seconds 30
}

# ── ETAPE 1 : Deploiement K8s ───────────────────────────────────
Title "ETAPE 1 - Deploiement Kubernetes"

Step "Suppression namespace gamenight..."
kubectl delete namespace gamenight --ignore-not-found 2>&1 | Out-Null
Start-Sleep -Seconds 5

Step "Application des manifests..."
$manifests = @(
    "k8s\00-namespace.yml","k8s\01-configmaps.yml","k8s\02-eureka-server.yml",
    "k8s\03-party-service.yml","k8s\04-player-service.yml","k8s\05-stats-service.yml",
    "k8s\06-api-gateway.yml","k8s\07-prometheus.yml","k8s\08-grafana.yml"
)
foreach ($m in $manifests) {
    kubectl apply -f "$ROOT\$m" 2>&1 | Out-Null
    Ok "$m applique"
}

# ── ETAPE 2 : Attente pods ──────────────────────────────────────
Title "ETAPE 2 - Attente demarrage des pods"

Info "Attente que tous les pods soient Ready (5 minutes max)..."
$timeout = 300; $elapsed = 0
while ($elapsed -lt $timeout) {
    $pods = kubectl get pods -n gamenight --no-headers 2>&1
    $notReady = $pods | Where-Object { $_ -ne "" -and $_ -notmatch "1/1\s+Running" }
    if (-not $notReady) { Ok "Tous les pods sont Running!"; break }
    Info "[${elapsed}s] $(($notReady | Measure-Object).Count) pod(s) pas encore prets..."
    Start-Sleep -Seconds 10
    $elapsed += 10
}
if ($elapsed -ge $timeout) { Fail "Timeout - pods non prets"; kubectl get pods -n gamenight; exit 1 }

Write-Host ""; kubectl get pods -n gamenight; Write-Host ""

# ── ETAPE 3 : Attente Eureka ────────────────────────────────────
Title "ETAPE 3 - Attente enregistrement Eureka (60s)"
Info "Attente 60s pour que tous les services soient enregistres dans Eureka..."
for ($i = 60; $i -gt 0; $i -= 5) { Info "Attente $i secondes..."; Start-Sleep -Seconds 5 }
Ok "Pret!"

# ── ETAPE 4 : Validation ────────────────────────────────────────
Title "ETAPE 4 - VALIDATION DES CRITERES"
$GATEWAY = "http://localhost:30095"

# 9.1 Fonctionnalites
Write-Host ""; Write-Host "  [9.1] FONCTIONNALITES" -ForegroundColor Cyan

Step "POST /parties..."
$party = Test-Ep "Party Service - creation" "$GATEWAY/parties" "POST" '{"name":"Poker Night Friday","gameType":"POKER","date":"2026-06-15"}' "gameType" "POKER"
$partyId = if ($party -and $party.id) { $party.id } else { 1 }

Step "GET /parties..."
Test-Ep "Party Service - liste" "$GATEWAY/parties" | Out-Null

Step "GET /parties/$partyId..."
Test-Ep "Party Service - par id" "$GATEWAY/parties/$partyId" | Out-Null

Step "POST /players..."
Test-Ep "Player - Alice"   "$GATEWAY/players" "POST" "{`"partyId`":$partyId,`"playerName`":`"Alice`"}"   "playerName" "Alice"   | Out-Null
Test-Ep "Player - Bob"     "$GATEWAY/players" "POST" "{`"partyId`":$partyId,`"playerName`":`"Bob`"}"     "playerName" "Bob"     | Out-Null
Test-Ep "Player - Charlie" "$GATEWAY/players" "POST" "{`"partyId`":$partyId,`"playerName`":`"Charlie`"}" "playerName" "Charlie" | Out-Null

Step "GET /players/party/$partyId..."
Test-Ep "Player Service - liste" "$GATEWAY/players/party/$partyId" | Out-Null

Step "GET /stats/$partyId (avec retry si Eureka pas encore stable)..."
$statsOk = $false
for ($attempt = 1; $attempt -le 5; $attempt++) {
    $total++
    try {
        $stats = Invoke-RestMethod -Uri "$GATEWAY/stats/$partyId" -TimeoutSec 15
        if ($stats.playersCount -eq 3) {
            Ok "Stats Service => playersCount=3"; $score++; $statsOk = $true; break
        } else {
            $total--
            Info "Tentative $attempt => playersCount=$($stats.playersCount), attente 10s..."
            Start-Sleep -Seconds 10
        }
    } catch {
        $total--
        Info "Tentative $attempt => erreur, attente 10s..."
        Start-Sleep -Seconds 10
    }
}
if (-not $statsOk) {
    $total++
    Fail "Stats Service => playersCount attendu 3 apres 5 tentatives"
}

# 9.2 Resilience
Write-Host ""; Write-Host "  [9.2] RESILIENCE - CircuitBreaker + Fallback" -ForegroundColor Cyan

Step "Arret player-service..."
kubectl scale deployment player-service -n gamenight --replicas=0 2>&1 | Out-Null
Info "Attente 45s que le CircuitBreaker detecte la panne..."
Start-Sleep -Seconds 45

$total++
$fallbackOk = $false
for ($attempt = 1; $attempt -le 6; $attempt++) {
    try {
        $fb = Invoke-RestMethod -Uri "$GATEWAY/stats/$partyId" -TimeoutSec 15
        if ($fb.playersCount -eq -1) {
            Ok "Fallback OK => playersCount=-1 (tentative $attempt)"; $score++; $fallbackOk = $true; break
        } else {
            Info "Tentative $attempt => playersCount=$($fb.playersCount), attente 10s..."
            Start-Sleep -Seconds 10
        }
    } catch {
        Info "Tentative $attempt => erreur HTTP, attente 10s..."
        Start-Sleep -Seconds 10
    }
}
if (-not $fallbackOk) { Fail "Fallback KO apres 6 tentatives (attendu playersCount=-1)" }

Step "Redemarrage player-service..."
kubectl scale deployment player-service -n gamenight --replicas=1 2>&1 | Out-Null
Info "Attente que player-service soit de nouveau Ready (90s max)..."
$ready = Wait-PodReady "player-service" 90
if ($ready) { Ok "player-service de nouveau Running"; Start-Sleep -Seconds 15 }
else { Info "player-service toujours en demarrage - attente supplementaire 20s..."; Start-Sleep -Seconds 20 }

# 9.3 Monitoring
Write-Host ""; Write-Host "  [9.3] MONITORING - Prometheus" -ForegroundColor Cyan

foreach ($svc in @(@{n="party-service";p=8091},@{n="player-service";p=8092},@{n="stats-service";p=8093})) {
    $total++
    $metricsOk = $false
    for ($attempt = 1; $attempt -le 4; $attempt++) {
        try {
            $pod = kubectl get pods -n gamenight -l "app=$($svc.n)" -o jsonpath='{.items[0].metadata.name}' 2>&1
            if (-not $pod -or $pod -match "Error") { Info "$($svc.n) pod pas pret, attente 10s..."; Start-Sleep -Seconds 10; continue }
            $ready = kubectl get pod -n gamenight $pod --no-headers 2>&1
            if ($ready -notmatch "1/1\s+Running") { Info "$($svc.n) pod pas Running, attente 10s..."; Start-Sleep -Seconds 10; continue }
            $metrics = kubectl exec -n gamenight $pod -- wget -q -O- "http://localhost:$($svc.p)/actuator/prometheus" 2>&1
            if ($metrics -match "http_server_requests") {
                Ok "$($svc.n) /actuator/prometheus OK"; $score++; $metricsOk = $true; break
            } else { Info "$($svc.n) tentative $attempt, attente 10s..."; Start-Sleep -Seconds 10 }
        } catch { Info "$($svc.n) tentative $attempt echouee, attente 10s..."; Start-Sleep -Seconds 10 }
    }
    if (-not $metricsOk) { Fail "$($svc.n) - metriques non trouvees apres 4 tentatives" }
}

$total++
try {
    $prom = Invoke-RestMethod -Uri "http://localhost:30091/api/v1/targets" -TimeoutSec 10
    $up = ($prom.data.activeTargets | Where-Object { $_.health -eq "up" }).Count
    Ok "Prometheus OK - $up targets UP"; $score++
} catch { Fail "Prometheus non accessible (port 30091)" }

# 9.4 Kubernetes
Write-Host ""; Write-Host "  [9.4] KUBERNETES" -ForegroundColor Cyan

$total++
$running = (kubectl get pods -n gamenight --no-headers 2>&1 | Where-Object { $_ -match "1/1\s+Running" }).Count
if ($running -ge 6) { Ok "$running pods Running"; $score++ }
else { Fail "Seulement $running pods Running (attendu >= 6)" }

# Bonus
Write-Host ""; Write-Host "  [BONUS] API GATEWAY + HPA" -ForegroundColor Cyan

$total++
$hpa = kubectl get hpa -n gamenight --no-headers 2>&1
if ($hpa -match "party-hpa") { Ok "HPA party-hpa present (+1pt)"; $score++ }
else { Fail "HPA non trouve" }

$total++
try {
    Invoke-RestMethod -Uri "$GATEWAY/parties" -TimeoutSec 10 | Out-Null
    Ok "API Gateway fonctionnel (+1pt)"; $score++
} catch { Fail "API Gateway non accessible" }

# Resultats
Title "RESULTATS FINAUX"
Write-Host ""
$col = if ($score -eq $total) { "Green" } elseif ($score -ge [math]::Floor($total * 0.8)) { "Yellow" } else { "Red" }
Write-Host "  Score : $score / $total criteres valides" -ForegroundColor $col
Write-Host ""
Write-Host "  URLs :"
Write-Host "    Eureka     : http://localhost:30099"
Write-Host "    API GW     : http://localhost:30095"
Write-Host "    Prometheus : http://localhost:30091"
Write-Host "    Grafana    : http://localhost:30092  (admin/admin)"
Write-Host ""
Read-Host "  Appuyez sur ENTREE pour fermer"
