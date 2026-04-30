#!/bin/bash
# ================================================================
# GameNight — Script de déploiement et validation (Mac/Linux)
# Usage : chmod +x scripts/run-mac.sh && ./scripts/run-mac.sh
# ================================================================

set -e
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
SCORE=0
TOTAL=0

# ── Couleurs ─────────────────────────────────────────────────────
RED='\033[0;31m'; GREEN='\033[0;32m'; YELLOW='\033[1;33m'
CYAN='\033[0;36m'; MAGENTA='\033[0;35m'; WHITE='\033[1;37m'; NC='\033[0m'

title()  { echo -e "\n${CYAN}========================================${NC}"; echo -e "${CYAN}  $1${NC}"; echo -e "${CYAN}========================================${NC}"; }
ok()     { echo -e "  ${GREEN}[OK]${NC} $1"; }
fail()   { echo -e "  ${RED}[ERREUR]${NC} $1"; }
info()   { echo -e "  ${YELLOW}[INFO]${NC} $1"; }
step()   { echo -e "\n  ${WHITE}>> $1${NC}"; }
pause()  { echo -e "\n  ${MAGENTA}$1${NC}"; read -p "  Appuyez sur ENTREE pour continuer..." _; }

# ── Helpers ───────────────────────────────────────────────────────
test_endpoint() {
    local label="$1" url="$2" method="${3:-GET}" body="$4" field="$5" expected="$6"
    TOTAL=$((TOTAL+1))
    local result
    if [ "$method" = "POST" ]; then
        result=$(curl -s -X POST "$url" -H "Content-Type: application/json" -d "$body" --max-time 10) || true
    else
        result=$(curl -s "$url" --max-time 10) || true
    fi

    if [ -z "$result" ]; then
        fail "$label => pas de reponse"
        return 1
    fi

    if [ -n "$field" ] && [ -n "$expected" ]; then
        local actual
        actual=$(echo "$result" | python3 -c "import sys,json; d=json.load(sys.stdin); print(d.get('$field',''))" 2>/dev/null || echo "")
        if [ "$actual" = "$expected" ]; then
            ok "$label => $field=$actual"
            SCORE=$((SCORE+1))
            echo "$result"
            return 0
        else
            fail "$label => attendu $field=$expected, obtenu '$actual'"
            echo "$result"
            return 1
        fi
    else
        ok "$label => reponse recue"
        SCORE=$((SCORE+1))
        echo "$result"
        return 0
    fi
}

# ================================================================
title "ETAPE 0 — Verification des prerequis"
# ================================================================
step "Java 17..."
if java -version 2>&1 | grep -q "17"; then
    ok "Java 17 detecte"
else
    fail "Java 17 requis — https://adoptium.net"
    exit 1
fi

step "Maven..."
if mvn -version &>/dev/null; then ok "Maven detecte"
else fail "Maven non trouve — https://maven.apache.org"; exit 1; fi

step "Docker..."
if docker info &>/dev/null; then ok "Docker actif"
else fail "Docker non demarre"; exit 1; fi

step "kubectl..."
if kubectl version --client &>/dev/null; then ok "kubectl detecte"
else fail "kubectl non trouve"; exit 1; fi

step "Cluster Kubernetes..."
if kubectl cluster-info &>/dev/null; then ok "Cluster accessible"
else fail "Cluster inaccessible — activez Kubernetes dans Docker Desktop"; exit 1; fi

# ================================================================
title "ETAPE 1 — Build Maven"
# ================================================================
SERVICES=("eureka-server" "api-gateway" "party-service" "player-service" "stats-service")

for svc in "${SERVICES[@]}"; do
    step "Build $svc..."
    cd "$ROOT/$svc"
    if mvn clean package -DskipTests -q; then
        ok "$svc build OK"
    else
        fail "Build $svc echoue"; exit 1
    fi
    cd "$ROOT"
done

# ================================================================
title "ETAPE 2 — Build des images Docker"
# ================================================================
declare -A IMAGES=(
    ["eureka-server"]="eureka-server:1.0"
    ["api-gateway"]="api-gateway:1.0"
    ["party-service"]="party-service:1.0"
    ["player-service"]="player-service:1.0"
    ["stats-service"]="stats-service:1.0"
)

for svc in "${!IMAGES[@]}"; do
    step "Build image ${IMAGES[$svc]}..."
    cd "$ROOT/$svc"
    docker build -t "${IMAGES[$svc]}" . -q
    ok "Image ${IMAGES[$svc]} creee"
    cd "$ROOT"
done

# ================================================================
title "ETAPE 3 — Deploiement Kubernetes"
# ================================================================
step "Suppression namespace gamenight existant..."
kubectl delete namespace gamenight --ignore-not-found &>/dev/null || true
sleep 3

step "Application des manifests..."
MANIFESTS=(
    "k8s/00-namespace.yml"
    "k8s/01-configmaps.yml"
    "k8s/02-eureka-server.yml"
    "k8s/03-party-service.yml"
    "k8s/04-player-service.yml"
    "k8s/05-stats-service.yml"
    "k8s/06-api-gateway.yml"
    "k8s/07-prometheus.yml"
    "k8s/08-grafana.yml"
)

for manifest in "${MANIFESTS[@]}"; do
    kubectl apply -f "$ROOT/$manifest" &>/dev/null
    ok "$manifest applique"
done

# ================================================================
title "ETAPE 4 — Attente demarrage des pods"
# ================================================================
info "Attente que tous les pods soient Ready (2-3 minutes max)..."
TIMEOUT=180
ELAPSED=0
INTERVAL=10

while [ $ELAPSED -lt $TIMEOUT ]; do
    NOT_READY=$(kubectl get pods -n gamenight --no-headers 2>/dev/null | grep -v "1/1.*Running" | wc -l)
    if [ "$NOT_READY" -eq 0 ]; then
        ok "Tous les pods sont Running!"
        break
    fi
    info "[${ELAPSED}s] $NOT_READY pod(s) pas encore prets..."
    sleep $INTERVAL
    ELAPSED=$((ELAPSED + INTERVAL))
done

if [ $ELAPSED -ge $TIMEOUT ]; then
    fail "Timeout - pods non prets:"
    kubectl get pods -n gamenight
    exit 1
fi

echo ""
kubectl get pods -n gamenight
echo ""

# ================================================================
title "ETAPE 5 — Attente enregistrement Eureka"
# ================================================================
info "Attente 30s pour l'enregistrement dans Eureka..."
for i in 30 25 20 15 10 5; do
    info "Attente $i secondes..."
    sleep 5
done
ok "Pret!"

# ================================================================
title "ETAPE 6 — VALIDATION DES CRITERES D'EVALUATION"
# ================================================================
GATEWAY="http://localhost:30095"
EUREKA="http://localhost:30099"

# --- 9.1 Fonctionnalites ---
echo -e "\n  ${CYAN}[9.1] FONCTIONNALITES${NC}"

step "Creation d'une soiree (POST /parties)..."
PARTY=$(test_endpoint "Party Service - creation" "$GATEWAY/parties" "POST" \
    '{"name":"Poker Night Friday","gameType":"POKER","date":"2026-06-15"}' "gameType" "POKER") || true
PARTY_ID=$(echo "$PARTY" | python3 -c "import sys,json; d=json.load(sys.stdin); print(d.get('id',1))" 2>/dev/null || echo "1")

step "Liste des soirees (GET /parties)..."
TOTAL=$((TOTAL+1))
if curl -s "$GATEWAY/parties" --max-time 10 | python3 -c "import sys,json; json.load(sys.stdin)" &>/dev/null; then
    ok "Party Service - liste OK"; SCORE=$((SCORE+1))
else fail "Party Service - liste echouee"; fi

step "Soiree par ID (GET /parties/$PARTY_ID)..."
TOTAL=$((TOTAL+1))
if curl -s "$GATEWAY/parties/$PARTY_ID" --max-time 10 | python3 -c "import sys,json; json.load(sys.stdin)" &>/dev/null; then
    ok "Party Service - par id OK"; SCORE=$((SCORE+1))
else fail "Party Service - par id echoue"; fi

step "Inscription joueurs..."
test_endpoint "Player - Alice" "$GATEWAY/players" "POST" \
    "{\"partyId\":$PARTY_ID,\"playerName\":\"Alice\"}" "playerName" "Alice" > /dev/null || true
test_endpoint "Player - Bob" "$GATEWAY/players" "POST" \
    "{\"partyId\":$PARTY_ID,\"playerName\":\"Bob\"}" "playerName" "Bob" > /dev/null || true
test_endpoint "Player - Charlie" "$GATEWAY/players" "POST" \
    "{\"partyId\":$PARTY_ID,\"playerName\":\"Charlie\"}" "playerName" "Charlie" > /dev/null || true

step "Liste joueurs (GET /players/party/$PARTY_ID)..."
TOTAL=$((TOTAL+1))
if curl -s "$GATEWAY/players/party/$PARTY_ID" --max-time 10 | python3 -c "import sys,json; json.load(sys.stdin)" &>/dev/null; then
    ok "Player Service - liste OK"; SCORE=$((SCORE+1))
else fail "Player Service - liste echouee"; fi

step "Stats (GET /stats/$PARTY_ID)..."
test_endpoint "Stats Service" "$GATEWAY/stats/$PARTY_ID" "GET" "" "playersCount" "3" > /dev/null || true

# --- 9.2 Resilience ---
echo -e "\n  ${CYAN}[9.2] RESILIENCE${NC}"

step "Arret player-service pour tester le fallback..."
kubectl scale deployment player-service -n gamenight --replicas=0 &>/dev/null
sleep 8

TOTAL=$((TOTAL+1))
FALLBACK=$(curl -s "$GATEWAY/stats/$PARTY_ID" --max-time 15) || true
PLAYERS_COUNT=$(echo "$FALLBACK" | python3 -c "import sys,json; d=json.load(sys.stdin); print(d.get('playersCount','?'))" 2>/dev/null || echo "?")
if [ "$PLAYERS_COUNT" = "-1" ]; then
    ok "[4pts] Fallback => playersCount=-1 ✓"
    SCORE=$((SCORE+1))
else
    fail "Fallback attendu -1, obtenu $PLAYERS_COUNT"
fi

step "Redemarrage player-service..."
kubectl scale deployment player-service -n gamenight --replicas=1 &>/dev/null
sleep 10

# --- 9.3 Monitoring ---
echo -e "\n  ${CYAN}[9.3] MONITORING${NC}"

MON_SERVICES=("party-service:8091" "player-service:8092" "stats-service:8093")
for entry in "${MON_SERVICES[@]}"; do
    svc="${entry%%:*}"
    port="${entry##*:}"
    TOTAL=$((TOTAL+1))
    POD=$(kubectl get pods -n gamenight -l app="$svc" -o jsonpath='{.items[0].metadata.name}' 2>/dev/null || echo "")
    if [ -n "$POD" ]; then
        METRICS=$(kubectl exec -n gamenight "$POD" -- wget -q -O- "http://localhost:$port/actuator/prometheus" 2>/dev/null || echo "")
        if echo "$METRICS" | grep -q "http_server_requests"; then
            ok "$svc expose /actuator/prometheus"
            SCORE=$((SCORE+1))
        else
            fail "$svc - metriques non trouvees"
        fi
    else
        fail "$svc - pod non trouve"
    fi
done

TOTAL=$((TOTAL+1))
PROM=$(curl -s "http://localhost:30091/api/v1/targets" --max-time 10 2>/dev/null || echo "")
UP_COUNT=$(echo "$PROM" | python3 -c "
import sys,json
try:
    d=json.load(sys.stdin)
    up=[t for t in d['data']['activeTargets'] if t['health']=='up']
    print(len(up))
except:
    print(0)
" 2>/dev/null || echo "0")
if [ "$UP_COUNT" -gt 0 ]; then
    ok "Prometheus accessible - $UP_COUNT targets UP"
    SCORE=$((SCORE+1))
else
    fail "Prometheus non accessible (port 30091)"
fi

# --- 9.4 Kubernetes ---
echo -e "\n  ${CYAN}[9.4] KUBERNETES${NC}"

TOTAL=$((TOTAL+1))
RUNNING=$(kubectl get pods -n gamenight --no-headers 2>/dev/null | grep -c "1/1.*Running" || echo "0")
if [ "$RUNNING" -ge 6 ]; then
    ok "[3pts] $RUNNING pods Running dans namespace gamenight"
    SCORE=$((SCORE+1))
else
    fail "Seulement $RUNNING pods Running (attendu >= 6)"
fi

# --- Bonus ---
echo -e "\n  ${CYAN}[BONUS] API GATEWAY + HPA${NC}"

TOTAL=$((TOTAL+1))
if kubectl get hpa party-hpa -n gamenight &>/dev/null; then
    ok "[+1pt] HorizontalPodAutoscaler party-hpa present"
    SCORE=$((SCORE+1))
else
    fail "HPA non trouve"
fi

TOTAL=$((TOTAL+1))
if curl -s "$GATEWAY/parties" --max-time 10 | python3 -c "import sys,json; json.load(sys.stdin)" &>/dev/null; then
    ok "[+1pt] API Gateway fonctionnel (port 30095)"
    SCORE=$((SCORE+1))
else
    fail "API Gateway non accessible"
fi

# ================================================================
title "RESULTATS FINAUX"
# ================================================================
echo ""
echo -e "  ${GREEN}Score : $SCORE / $TOTAL criteres valides${NC}"
echo ""
echo -e "  ${WHITE}URLs disponibles :${NC}"
echo -e "    Eureka     : http://localhost:30099"
echo -e "    API GW     : http://localhost:30095"
echo -e "    Prometheus : http://localhost:30091"
echo -e "    Grafana    : http://localhost:30092  (admin/admin)"
echo ""

pause "Validation terminee."
