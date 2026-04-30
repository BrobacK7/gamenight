#!/bin/bash
# ================================================================
# GameNight - Script de deploiement et validation (Mac/Linux)
# Usage : chmod +x scripts/run-mac.sh && ./scripts/run-mac.sh
# ================================================================

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
SCORE=0
TOTAL=0

RED='\033[0;31m'; GREEN='\033[0;32m'; YELLOW='\033[1;33m'
CYAN='\033[0;36m'; WHITE='\033[1;37m'; NC='\033[0m'

title() { echo -e "\n${CYAN}========================================${NC}"; echo -e "${CYAN}  $1${NC}"; echo -e "${CYAN}========================================${NC}"; }
ok()    { echo -e "  ${GREEN}[OK]${NC} $1"; }
fail()  { echo -e "  ${RED}[ERREUR]${NC} $1"; }
info()  { echo -e "  ${YELLOW}[INFO]${NC} $1"; }
step()  { echo -e "\n  ${WHITE}>> $1${NC}"; }

wait_pod_ready() {
    local label="$1" max="$2" elapsed=0
    while [ $elapsed -lt $max ]; do
        if kubectl get pods -n gamenight -l "app=$label" --no-headers 2>/dev/null | grep -q "1/1.*Running"; then
            return 0
        fi
        sleep 5; elapsed=$((elapsed+5))
    done
    return 1
}

test_ep() {
    local label="$1" url="$2" method="${3:-GET}" body="$4" field="$5" expected="$6"
    TOTAL=$((TOTAL+1))
    local result
    if [ "$method" = "POST" ]; then
        result=$(curl -s -X POST "$url" -H "Content-Type: application/json" -d "$body" --max-time 15 2>/dev/null) || true
    else
        result=$(curl -s "$url" --max-time 15 2>/dev/null) || true
    fi
    if [ -z "$result" ]; then fail "$label => pas de reponse"; return 1; fi
    if [ -n "$field" ] && [ -n "$expected" ]; then
        local actual
        actual=$(echo "$result" | python3 -c "import sys,json; d=json.load(sys.stdin); print(d.get('$field',''))" 2>/dev/null || echo "")
        if [ "$actual" = "$expected" ]; then ok "$label => $field=$actual"; SCORE=$((SCORE+1)); echo "$result"; return 0
        else fail "$label => attendu $field=$expected, obtenu '$actual'"; echo "$result"; return 1; fi
    else
        ok "$label => OK"; SCORE=$((SCORE+1)); echo "$result"; return 0
    fi
}

# ETAPE 0
title "ETAPE 0 - Verification des prerequis"

step "Java 17..."
if java -version 2>&1 | grep -q "17"; then ok "Java 17 detecte"
else fail "Java 17 requis - https://adoptium.net"; exit 1; fi

step "Maven..."
if mvn -version &>/dev/null; then ok "Maven detecte"
else fail "Maven non trouve - https://maven.apache.org"; exit 1; fi

step "Docker..."
if docker info &>/dev/null; then ok "Docker actif"
else fail "Docker non demarre"; exit 1; fi

step "kubectl..."
if kubectl version --client &>/dev/null; then ok "kubectl detecte"
else fail "kubectl non trouve"; exit 1; fi

step "Cluster Kubernetes..."
if kubectl cluster-info &>/dev/null; then ok "Cluster accessible"
else fail "Cluster inaccessible - activez Kubernetes dans Docker Desktop"; exit 1; fi

# ETAPE 1
title "ETAPE 1 - Build Maven"

for svc in eureka-server api-gateway party-service player-service stats-service; do
    step "Build $svc..."
    cd "$ROOT/$svc"
    if mvn clean package -DskipTests -q; then ok "$svc build OK"
    else fail "Build $svc echoue"; exit 1; fi
    cd "$ROOT"
done

# ETAPE 2
title "ETAPE 2 - Build des images Docker"

declare -A IMAGES=(
    ["eureka-server"]="eureka-server:1.0" ["api-gateway"]="api-gateway:1.0"
    ["party-service"]="party-service:1.0" ["player-service"]="player-service:1.0"
    ["stats-service"]="stats-service:1.0"
)
for svc in "${!IMAGES[@]}"; do
    step "Build image ${IMAGES[$svc]}..."
    cd "$ROOT/$svc"
    docker build -t "${IMAGES[$svc]}" . -q
    ok "Image ${IMAGES[$svc]} creee"
    cd "$ROOT"
done

# ETAPE 3
title "ETAPE 3 - Deploiement Kubernetes"

step "Suppression namespace gamenight..."
kubectl delete namespace gamenight --ignore-not-found &>/dev/null || true
sleep 5

step "Application des manifests..."
for m in k8s/00-namespace.yml k8s/01-configmaps.yml k8s/02-eureka-server.yml \
         k8s/03-party-service.yml k8s/04-player-service.yml k8s/05-stats-service.yml \
         k8s/06-api-gateway.yml k8s/07-prometheus.yml k8s/08-grafana.yml; do
    kubectl apply -f "$ROOT/$m" &>/dev/null
    ok "$m applique"
done

# ETAPE 4
title "ETAPE 4 - Attente demarrage des pods"

info "Attente que tous les pods soient Ready (5 minutes max)..."
TIMEOUT=300; ELAPSED=0
while [ $ELAPSED -lt $TIMEOUT ]; do
    NOT_READY=$(kubectl get pods -n gamenight --no-headers 2>/dev/null | grep -v "1/1.*Running" | grep -c "" || echo "0")
    if [ "$NOT_READY" -eq 0 ]; then ok "Tous les pods sont Running!"; break; fi
    info "[${ELAPSED}s] $NOT_READY pod(s) pas encore prets..."
    sleep 10; ELAPSED=$((ELAPSED+10))
done
if [ $ELAPSED -ge $TIMEOUT ]; then fail "Timeout - pods non prets"; kubectl get pods -n gamenight; exit 1; fi
echo ""; kubectl get pods -n gamenight; echo ""

# ETAPE 5
title "ETAPE 5 - Attente enregistrement Eureka (60s)"
info "Attente 60s pour que tous les services soient enregistres dans Eureka..."
for i in 60 55 50 45 40 35 30 25 20 15 10 5; do
    info "Attente $i secondes..."; sleep 5
done
ok "Pret!"

# ETAPE 6
title "ETAPE 6 - VALIDATION DES CRITERES"
GATEWAY="http://localhost:30095"

echo -e "\n  ${CYAN}[9.1] FONCTIONNALITES${NC}"

step "POST /parties..."
PARTY=$(test_ep "Party Service - creation" "$GATEWAY/parties" "POST" \
    '{"name":"Poker Night Friday","gameType":"POKER","date":"2026-06-15"}' "gameType" "POKER") || true
PARTY_ID=$(echo "$PARTY" | python3 -c "import sys,json; d=json.load(sys.stdin); print(d.get('id',1))" 2>/dev/null || echo "1")

step "GET /parties..."
TOTAL=$((TOTAL+1))
if curl -s "$GATEWAY/parties" --max-time 10 | python3 -c "import sys,json; json.load(sys.stdin)" &>/dev/null; then
    ok "Party Service - liste OK"; SCORE=$((SCORE+1))
else fail "Party Service - liste echouee"; fi

step "GET /parties/$PARTY_ID..."
TOTAL=$((TOTAL+1))
if curl -s "$GATEWAY/parties/$PARTY_ID" --max-time 10 | python3 -c "import sys,json; json.load(sys.stdin)" &>/dev/null; then
    ok "Party Service - par id OK"; SCORE=$((SCORE+1))
else fail "Party Service - par id echoue"; fi

step "POST /players..."
test_ep "Player - Alice"   "$GATEWAY/players" "POST" "{\"partyId\":$PARTY_ID,\"playerName\":\"Alice\"}"   "playerName" "Alice"   > /dev/null || true
test_ep "Player - Bob"     "$GATEWAY/players" "POST" "{\"partyId\":$PARTY_ID,\"playerName\":\"Bob\"}"     "playerName" "Bob"     > /dev/null || true
test_ep "Player - Charlie" "$GATEWAY/players" "POST" "{\"partyId\":$PARTY_ID,\"playerName\":\"Charlie\"}" "playerName" "Charlie" > /dev/null || true

step "GET /players/party/$PARTY_ID..."
TOTAL=$((TOTAL+1))
if curl -s "$GATEWAY/players/party/$PARTY_ID" --max-time 10 | python3 -c "import sys,json; json.load(sys.stdin)" &>/dev/null; then
    ok "Player Service - liste OK"; SCORE=$((SCORE+1))
else fail "Player Service - liste echouee"; fi

step "GET /stats/$PARTY_ID (avec retry)..."
STATS_OK=false
for attempt in 1 2 3 4 5; do
    TOTAL=$((TOTAL+1))
    RESULT=$(curl -s "$GATEWAY/stats/$PARTY_ID" --max-time 15 2>/dev/null) || true
    COUNT=$(echo "$RESULT" | python3 -c "import sys,json; d=json.load(sys.stdin); print(d.get('playersCount','?'))" 2>/dev/null || echo "?")
    if [ "$COUNT" = "3" ]; then ok "Stats Service => playersCount=3"; SCORE=$((SCORE+1)); STATS_OK=true; break
    else TOTAL=$((TOTAL-1)); info "Tentative $attempt => playersCount=$COUNT, attente 10s..."; sleep 10; fi
done
if [ "$STATS_OK" = "false" ]; then TOTAL=$((TOTAL+1)); fail "Stats Service => playersCount attendu 3 apres 5 tentatives"; fi

echo -e "\n  ${CYAN}[9.2] RESILIENCE - CircuitBreaker + Fallback${NC}"

step "Arret player-service..."
kubectl scale deployment player-service -n gamenight --replicas=0 &>/dev/null
info "Attente 45s que le CircuitBreaker detecte la panne..."
sleep 45

TOTAL=$((TOTAL+1))
FALLBACK_OK=false
for attempt in 1 2 3 4 5 6; do
    FB=$(curl -s "$GATEWAY/stats/$PARTY_ID" --max-time 15 2>/dev/null) || true
    COUNT=$(echo "$FB" | python3 -c "import sys,json; d=json.load(sys.stdin); print(d.get('playersCount','?'))" 2>/dev/null || echo "?")
    if [ "$COUNT" = "-1" ]; then ok "Fallback OK => playersCount=-1 (tentative $attempt)"; SCORE=$((SCORE+1)); FALLBACK_OK=true; break
    else info "Tentative $attempt => playersCount=$COUNT, attente 10s..."; sleep 10; fi
done
if [ "$FALLBACK_OK" = "false" ]; then fail "Fallback KO apres 6 tentatives (attendu playersCount=-1)"; fi

step "Redemarrage player-service..."
kubectl scale deployment player-service -n gamenight --replicas=1 &>/dev/null
info "Attente que player-service soit de nouveau Ready (90s max)..."
if wait_pod_ready "player-service" 90; then ok "player-service de nouveau Running"; sleep 15
else info "player-service toujours en demarrage - attente supplementaire 20s..."; sleep 20; fi

echo -e "\n  ${CYAN}[9.3] MONITORING - Prometheus${NC}"

for entry in "party-service:8091" "player-service:8092" "stats-service:8093"; do
    svc="${entry%%:*}"; port="${entry##*:}"
    TOTAL=$((TOTAL+1)); METRICS_OK=false
    for attempt in 1 2 3 4; do
        POD=$(kubectl get pods -n gamenight -l "app=$svc" -o jsonpath='{.items[0].metadata.name}' 2>/dev/null || echo "")
        if [ -z "$POD" ]; then info "$svc pod pas pret, attente 10s..."; sleep 10; continue; fi
        STATUS=$(kubectl get pod -n gamenight "$POD" --no-headers 2>/dev/null || echo "")
        if ! echo "$STATUS" | grep -q "1/1.*Running"; then info "$svc pod pas Running, attente 10s..."; sleep 10; continue; fi
        METRICS=$(kubectl exec -n gamenight "$POD" -- wget -q -O- "http://localhost:$port/actuator/prometheus" 2>/dev/null || echo "")
        if echo "$METRICS" | grep -q "http_server_requests"; then
            ok "$svc /actuator/prometheus OK"; SCORE=$((SCORE+1)); METRICS_OK=true; break
        else info "$svc tentative $attempt, attente 10s..."; sleep 10; fi
    done
    if [ "$METRICS_OK" = "false" ]; then fail "$svc - metriques non trouvees apres 4 tentatives"; fi
done

TOTAL=$((TOTAL+1))
PROM=$(curl -s "http://localhost:30091/api/v1/targets" --max-time 10 2>/dev/null || echo "")
UP=$(echo "$PROM" | python3 -c "
import sys,json
try:
    d=json.load(sys.stdin)
    print(len([t for t in d['data']['activeTargets'] if t['health']=='up']))
except: print(0)
" 2>/dev/null || echo "0")
if [ "$UP" -gt 0 ]; then ok "Prometheus OK - $UP targets UP"; SCORE=$((SCORE+1))
else fail "Prometheus non accessible (port 30091)"; fi

echo -e "\n  ${CYAN}[9.4] KUBERNETES${NC}"

TOTAL=$((TOTAL+1))
RUNNING=$(kubectl get pods -n gamenight --no-headers 2>/dev/null | grep -c "1/1.*Running" || echo "0")
if [ "$RUNNING" -ge 6 ]; then ok "$RUNNING pods Running"; SCORE=$((SCORE+1))
else fail "Seulement $RUNNING pods Running (attendu >= 6)"; fi

echo -e "\n  ${CYAN}[BONUS] API GATEWAY + HPA${NC}"

TOTAL=$((TOTAL+1))
if kubectl get hpa party-hpa -n gamenight &>/dev/null; then ok "HPA party-hpa present (+1pt)"; SCORE=$((SCORE+1))
else fail "HPA non trouve"; fi

TOTAL=$((TOTAL+1))
if curl -s "$GATEWAY/parties" --max-time 10 | python3 -c "import sys,json; json.load(sys.stdin)" &>/dev/null; then
    ok "API Gateway fonctionnel (+1pt)"; SCORE=$((SCORE+1))
else fail "API Gateway non accessible"; fi

title "RESULTATS FINAUX"
echo ""
echo -e "  ${GREEN}Score : $SCORE / $TOTAL criteres valides${NC}"
echo ""
echo "  URLs :"
echo "    Eureka     : http://localhost:30099"
echo "    API GW     : http://localhost:30095"
echo "    Prometheus : http://localhost:30091"
echo "    Grafana    : http://localhost:30092  (admin/admin)"
echo ""
read -p "  Appuyez sur ENTREE pour fermer..." _
