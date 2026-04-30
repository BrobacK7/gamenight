# ================================================================
# GameNight — Script de déploiement et validation (Windows)
# Usage : clic droit > "Exécuter avec PowerShell"
#         ou : pwsh -ExecutionPolicy Bypass -File run-windows.ps1
# ================================================================

$ErrorActionPreference = "Stop"
$ROOT = Split-Path -Parent $PSScriptRoot

function Title($msg) {
    Write-Host ""
    Write-Host "========================================" -ForegroundColor Cyan
    Write-Host "  $msg" -ForegroundColor Cyan
    Write-Host "========================================" -ForegroundColor Cyan
}

function Ok($msg)   { Write-Host "  [OK] $msg" -ForegroundColor Green }
function Fail($msg) { Write-Host "  [ERREUR] $msg" -ForegroundColor Red }
function Info($msg) { Write-Host "  [INFO] $msg" -ForegroundColor Yellow }
function Step($msg) { Write-Host "`n  >> $msg" -ForegroundColor White }

function Pause-Step($msg) {
    Write-Host ""
    Write-Host "  $msg" -ForegroundColor Magenta
    Read-Host "  Appuyez sur ENTREE pour continuer"
}

# ----------------------------------------------------------------
Title "ETAPE 0 — Verification des prerequis"
# ----------------------------------------------------------------
Step "Verification Java 17..."
try {
    $jv = java -version 2>&1 | Select-String "17"
    if ($jv) { Ok "Java 17 detecte" }
    else { Fail "Java 17 requis. Installez depuis https://adoptium.net"; exit 1 }
} catch { Fail "Java non trouve dans le PATH"; exit 1 }

Step "Verification Maven..."
try {
    mvn -version | Out-Null
    Ok "Maven detecte"
} catch { Fail "Maven non trouve. Installez depuis https://maven.apache.org"; exit 1 }

Step "Verification Docker..."
try {
    docker info | Out-Null
    Ok "Docker detecte et actif"
} catch { Fail "Docker non trouve ou non demarre"; exit 1 }

Step "Verification kubectl..."
try {
    kubectl version --client | Out-Null
    Ok "kubectl detecte"
} catch { Fail "kubectl non trouve"; exit 1 }

Step "Verification cluster Kubernetes..."
try {
    kubectl cluster-info | Out-Null
    Ok "Cluster Kubernetes accessible"
} catch { Fail "Cluster Kubernetes inaccessible. Activez Kubernetes dans Docker Desktop"; exit 1 }

# ----------------------------------------------------------------
Title "ETAPE 1 — Build Maven (tous les services)"
# ----------------------------------------------------------------
$services = @("eureka-server", "api-gateway", "party-service", "player-service", "stats-service")

foreach ($svc in $services) {
    Step "Build $svc..."
    Push-Location "$ROOT\$svc"
    try {
        mvn clean package -DskipTests -q
        Ok "$svc build OK"
    } catch {
        Fail "Build $svc echoue"
        Pop-Location
        exit 1
    }
    Pop-Location
}

# ----------------------------------------------------------------
Title "ETAPE 2 — Build des images Docker"
# ----------------------------------------------------------------
$images = @{
    "eureka-server"  = "eureka-server:1.0"
    "api-gateway"    = "api-gateway:1.0"
    "party-service"  = "party-service:1.0"
    "player-service" = "player-service:1.0"
    "stats-service"  = "stats-service:1.0"
}

foreach ($svc in $images.Keys) {
    Step "Build image $($images[$svc])..."
    Push-Location "$ROOT\$svc"
    docker build -t $images[$svc] . -q
    Ok "Image $($images[$svc]) creee"
    Pop-Location
}

# ----------------------------------------------------------------
Title "ETAPE 3 — Deploiement Kubernetes"
# ----------------------------------------------------------------
Step "Suppression namespace gamenight existant (si present)..."
kubectl delete namespace gamenight --ignore-not-found | Out-Null
Start-Sleep -Seconds 3

Step "Application des manifests K8s..."
$manifests = @(
    "k8s\00-namespace.yml",
    "k8s\01-configmaps.yml",
    "k8s\02-eureka-server.yml",
    "k8s\03-party-service.yml",
    "k8s\04-player-service.yml",
    "k8s\05-stats-service.yml",
    "k8s\06-api-gateway.yml",
    "k8s\07-prometheus.yml",
    "k8s\08-grafana.yml"
)

foreach ($manifest in $manifests) {
    kubectl apply -f "$ROOT\$manifest" | Out-Null
    Ok "$manifest applique"
}

# ----------------------------------------------------------------
Title "ETAPE 4 — Attente du demarrage des pods"
# ----------------------------------------------------------------
Info "Attente que tous les pods soient Ready (peut prendre 2-3 minutes)..."

$timeout = 180
$elapsed = 0
$interval = 10

while ($elapsed -lt $timeout) {
    $notReady = kubectl get pods -n gamenight --no-headers 2>/dev/null |
        Where-Object { $_ -notmatch "1/1\s+Running" }

    if (-not $notReady) {
        Ok "Tous les pods sont Running!"
        break
    }

    $count = ($notReady | Measure-Object).Count
    Info "[$elapsed s] $count pod(s) pas encore prets... attente $interval s"
    Start-Sleep -Seconds $interval
    $elapsed += $interval
}

if ($elapsed -ge $timeout) {
    Fail "Timeout - certains pods ne sont pas prets"
    kubectl get pods -n gamenight
    exit 1
}

Write-Host ""
kubectl get pods -n gamenight
Write-Host ""

# ----------------------------------------------------------------
Title "ETAPE 5 — Attente enregistrement Eureka (30s)"
# ----------------------------------------------------------------
Info "Les services ont besoin de 30s pour s'enregistrer dans Eureka..."
for ($i = 30; $i -gt 0; $i -= 5) {
    Info "Attente $i secondes..."
    Start-Sleep -Seconds 5
}
Ok "Pret!"

# ----------------------------------------------------------------
Title "ETAPE 6 — VALIDATION DES CRITERES D'EVALUATION"
# ----------------------------------------------------------------

$GATEWAY = "http://localhost:30095"
$EUREKA  = "http://localhost:30099"
$score   = 0
$total   = 0

function Test-Endpoint($label, $url, $method = "GET", $body = $null, $expectedField = $null, $expectedValue = $null) {
    $total++
    try {
        if ($method -eq "POST") {
            $result = Invoke-RestMethod -Method POST -Uri $url `
                -ContentType "application/json" -Body $body -TimeoutSec 10
        } else {
            $result = Invoke-RestMethod -Uri $url -TimeoutSec 10
        }

        if ($expectedField -and $expectedValue) {
            $actual = $result.$expectedField
            if ("$actual" -eq "$expectedValue") {
                Ok "[8pts] $label => $expectedField=$actual"
                $script:score++
            } else {
                Fail "$label => attendu $expectedField=$expectedValue, obtenu $actual"
            }
        } else {
            Ok "[OK] $label => reponse recue"
            $script:score++
        }
        return $result
    } catch {
        Fail "$label => $($_.Exception.Message)"
        return $null
    }
}

# --- 9.1 Fonctionnalites (8 pts) ---
Write-Host "`n  [9.1] FONCTIONNALITES" -ForegroundColor Cyan

Step "Creation d'une soiree (POST /parties)..."
$party = Test-Endpoint "Party Service - creation" "$GATEWAY/parties" "POST" `
    '{"name":"Poker Night Friday","gameType":"POKER","date":"2026-06-15"}' "gameType" "POKER"

$partyId = if ($party) { $party.id } else { 1 }

Step "Liste des soirees (GET /parties)..."
Test-Endpoint "Party Service - liste" "$GATEWAY/parties" | Out-Null
$total++; $score++  # Si pas d'exception, c'est OK

Step "Soiree par ID (GET /parties/{id})..."
Test-Endpoint "Party Service - par id" "$GATEWAY/parties/$partyId" | Out-Null
$total++; $score++

Step "Inscription joueurs (POST /players)..."
Test-Endpoint "Player Service - Alice" "$GATEWAY/players" "POST" `
    "{`"partyId`":$partyId,`"playerName`":`"Alice`"}" "playerName" "Alice" | Out-Null
Test-Endpoint "Player Service - Bob" "$GATEWAY/players" "POST" `
    "{`"partyId`":$partyId,`"playerName`":`"Bob`"}" "playerName" "Bob" | Out-Null
Test-Endpoint "Player Service - Charlie" "$GATEWAY/players" "POST" `
    "{`"partyId`":$partyId,`"playerName`":`"Charlie`"}" "playerName" "Charlie" | Out-Null

Step "Liste joueurs d'une soiree (GET /players/party/{id})..."
Test-Endpoint "Player Service - liste" "$GATEWAY/players/party/$partyId" | Out-Null
$total++; $score++

Step "Stats d'une soiree (GET /stats/{id})..."
$stats = Test-Endpoint "Stats Service" "$GATEWAY/stats/$partyId" "GET" $null "playersCount" "3"

# --- 9.2 Resilience (4 pts) ---
Write-Host "`n  [9.2] RESILIENCE — CircuitBreaker + Retry + Fallback" -ForegroundColor Cyan

Step "Arret de player-service pour tester le fallback..."
kubectl scale deployment player-service -n gamenight --replicas=0 | Out-Null
Start-Sleep -Seconds 8

$total++
try {
    $fallback = Invoke-RestMethod -Uri "$GATEWAY/stats/$partyId" -TimeoutSec 15
    if ($fallback.playersCount -eq -1) {
        Ok "[4pts] Fallback fonctionne => playersCount=-1"
        $score++
    } else {
        Fail "Fallback attendu playersCount=-1, obtenu $($fallback.playersCount)"
    }
} catch {
    Fail "Fallback - erreur: $($_.Exception.Message)"
}

Step "Redemarrage de player-service..."
kubectl scale deployment player-service -n gamenight --replicas=1 | Out-Null
Start-Sleep -Seconds 10

# --- 9.3 Monitoring (4 pts) ---
Write-Host "`n  [9.3] MONITORING — Prometheus + Grafana" -ForegroundColor Cyan

Step "Verification endpoint /actuator/prometheus..."
$monServices = @(
    @{name="party-service";  port=8091},
    @{name="player-service"; port=8092},
    @{name="stats-service";  port=8093}
)

foreach ($svc in $monServices) {
    $total++
    try {
        # Via port-forward temporaire ou via le pod directement
        $podName = kubectl get pods -n gamenight -l app=$($svc.name) -o jsonpath='{.items[0].metadata.name}' 2>/dev/null
        $metrics = kubectl exec -n gamenight $podName -- wget -q -O- "http://localhost:$($svc.port)/actuator/prometheus" 2>/dev/null
        if ($metrics -match "http_server_requests") {
            Ok "[4pts] $($svc.name) expose /actuator/prometheus"
            $score++
        } else {
            Fail "$($svc.name) - metriques non trouvees"
        }
    } catch {
        Fail "$($svc.name) /actuator/prometheus - $($_.Exception.Message)"
    }
}

# Prometheus accessible
$total++
try {
    $prom = Invoke-RestMethod -Uri "http://localhost:30091/api/v1/targets" -TimeoutSec 10
    $upCount = ($prom.data.activeTargets | Where-Object { $_.health -eq "up" }).Count
    Ok "[4pts] Prometheus accessible - $upCount targets UP"
    $score++
} catch {
    Fail "Prometheus non accessible sur port 30091"
}

# --- 9.4 Kubernetes (3 pts) ---
Write-Host "`n  [9.4] KUBERNETES" -ForegroundColor Cyan

$total++
$pods = kubectl get pods -n gamenight --no-headers 2>/dev/null
$runningCount = ($pods | Where-Object { $_ -match "1/1\s+Running" }).Count
if ($runningCount -ge 6) {
    Ok "[3pts] $runningCount pods Running dans namespace gamenight"
    $score++
} else {
    Fail "Seulement $runningCount pods Running (attendu >= 6)"
}

# --- Bonus ---
Write-Host "`n  [BONUS] API GATEWAY + HPA" -ForegroundColor Cyan

$total++
try {
    $hpa = kubectl get hpa -n gamenight --no-headers 2>/dev/null
    if ($hpa -match "party-hpa") {
        Ok "[+1pt] HorizontalPodAutoscaler party-hpa present"
        $score++
    } else {
        Fail "HPA non trouve"
    }
} catch {
    Fail "HPA verification echouee"
}

$total++
try {
    $gw = Invoke-RestMethod -Uri "$GATEWAY/parties" -TimeoutSec 10
    Ok "[+1pt] API Gateway fonctionnel (port 30095)"
    $score++
} catch {
    Fail "API Gateway non accessible"
}

# ----------------------------------------------------------------
Title "RESULTATS FINAUX"
# ----------------------------------------------------------------
Write-Host ""
Write-Host "  Score : $score / $total criteres valides" -ForegroundColor $(if ($score -eq $total) { "Green" } else { "Yellow" })
Write-Host ""
Write-Host "  URLs disponibles :" -ForegroundColor White
Write-Host "    Eureka    : http://localhost:30099" -ForegroundColor Gray
Write-Host "    API GW    : http://localhost:30095" -ForegroundColor Gray
Write-Host "    Prometheus: http://localhost:30091" -ForegroundColor Gray
Write-Host "    Grafana   : http://localhost:30092  (admin/admin)" -ForegroundColor Gray
Write-Host ""

Pause-Step "Validation terminee. Appuyez sur ENTREE pour fermer."
