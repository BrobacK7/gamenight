# GameNight — Plateforme Microservices

Architecture microservices Spring Boot pour organiser des soirées de jeux.

## Stack technique

- **Java 17** + Spring Boot 3.2.0
- **Spring Cloud 2023.0.0** (Eureka, OpenFeign, Gateway)
- **Resilience4j** (CircuitBreaker, Retry)
- **Prometheus + Grafana** (monitoring)
- **Kubernetes** (déploiement)
- **H2** (base de données en mémoire)

## Architecture

```
Client → API Gateway (8090)
              ├── /parties/** → Party Service (8091)
              ├── /players/** → Player Service (8092)
              └── /stats/**  → Stats Service (8093)
                                    ├── appelle Party Service (Feign)
                                    └── appelle Player Service (Feign + CircuitBreaker)

Tous les services s'enregistrent dans Eureka (8761 / exposé 8099)
Prometheus (9090) scrape les métriques de tous les services
Grafana (3000) visualise les métriques Prometheus
```

Le schéma d'architecture complet est disponible dans `docs/architecture.png`.

## Structure du projet

```
gamenight/
├── eureka-server/
├── api-gateway/
├── party-service/
├── player-service/
├── stats-service/
├── k8s/
│   ├── 00-namespace.yml
│   ├── 01-configmaps.yml
│   ├── 02-eureka-server.yml
│   ├── 03-party-service.yml
│   ├── 04-player-service.yml
│   ├── 05-stats-service.yml
│   ├── 06-api-gateway.yml
│   ├── 07-prometheus.yml
│   └── 08-grafana.yml
├── monitoring/
│   └── prometheus.yml
├── scripts/
│   ├── run-windows.ps1
│   └── run-mac.sh
│   └── README_SCRIPTS.md
├── docs/
│   └── architecture.png
├── docker-compose.yml
└── README.md
```

---

## Lancement rapide (script automatique)

Les scripts buildent, déploient sur Kubernetes et valident tous les critères automatiquement.

### Windows

```powershell
powershell -ExecutionPolicy Bypass -File scripts\run-windows.ps1
```

### Mac / Linux

```bash
chmod +x scripts/run-mac.sh && ./scripts/run-mac.sh
```

---

## Lancement manuel avec Docker Compose

### 1. Build de tous les services

```bash
cd eureka-server  && mvn clean package -DskipTests && cd ..
cd api-gateway    && mvn clean package -DskipTests && cd ..
cd party-service  && mvn clean package -DskipTests && cd ..
cd player-service && mvn clean package -DskipTests && cd ..
cd stats-service  && mvn clean package -DskipTests && cd ..
```

### 2. Lancement

```bash
docker compose up -d --build
```

### 3. Vérification

| Service        | URL                                      |
|----------------|------------------------------------------|
| Eureka         | http://localhost:8099                    |
| API Gateway    | http://localhost:8090                    |
| Party Service  | http://localhost:8091/parties            |
| Player Service | http://localhost:8092/players/party/1    |
| Stats Service  | http://localhost:8093/stats/1            |
| Prometheus     | http://localhost:9090                    |
| Grafana        | http://localhost:3000 (admin/admin)      |

---

## Endpoints API

### Party Service — `POST /parties`
```json
{
  "name": "Poker Night Friday",
  "gameType": "POKER",
  "date": "2026-06-15"
}
```

### Player Service — `POST /players`
```json
{
  "partyId": 1,
  "playerName": "Alice"
}
```

### Stats Service — `GET /stats/{partyId}`
```json
{
  "partyName": "Poker Night Friday",
  "gameType": "POKER",
  "playersCount": 3
}
```

---

## Accès aux métriques Prometheus

Chaque service expose ses métriques sur `/actuator/prometheus` :

```bash
curl http://localhost:8091/actuator/prometheus
curl http://localhost:8092/actuator/prometheus
curl http://localhost:8093/actuator/prometheus
```

Métriques clés dans Grafana :
- `http_server_requests_seconds_count` — nombre de requêtes
- `http_server_requests_seconds_sum` — temps de réponse total
- `resilience4j_circuitbreaker_state` — état du circuit breaker

---

## Déploiement Kubernetes

### Prérequis

- Docker Desktop avec Kubernetes activé (Settings → Kubernetes → Enable Kubernetes)
- `kubectl` configuré
- Images Docker buildées localement

### 1. Build des images Docker

```bash
cd eureka-server  && mvn clean package -DskipTests && docker build -t eureka-server:1.0 . && cd ..
cd api-gateway    && mvn clean package -DskipTests && docker build -t api-gateway:1.0 . && cd ..
cd party-service  && mvn clean package -DskipTests && docker build -t party-service:1.0 . && cd ..
cd player-service && mvn clean package -DskipTests && docker build -t player-service:1.0 . && cd ..
cd stats-service  && mvn clean package -DskipTests && docker build -t stats-service:1.0 . && cd ..
```

> Si vous utilisez minikube : `eval $(minikube docker-env)` avant de builder.

### 2. Déploiement

```bash
kubectl apply -f k8s/
```

### 3. Vérification des pods

```bash
kubectl get pods -n gamenight
kubectl get services -n gamenight
```

### 4. Accès aux services via NodePort

| Service    | URL                          |
|------------|------------------------------|
| Eureka     | http://localhost:30099       |
| API Gateway| http://localhost:30095       |
| Prometheus | http://localhost:30091       |
| Grafana    | http://localhost:30092       |

### 5. Supprimer le déploiement

```bash
kubectl delete namespace gamenight
```

---

## Configuration Grafana

1. Aller sur http://localhost:3000 (admin/admin)
2. Ajouter une datasource : **Prometheus** → URL `http://prometheus:9090`
3. Créer un dashboard avec les métriques :
   - `http_server_requests_seconds_count` (nombre de requêtes)
   - `rate(http_server_requests_seconds_sum[1m])` (temps de réponse)
   - `up` (état de santé)

---

## Résilience applicative

Le Stats Service utilise **Resilience4j** pour appeler Player Service.
Le `@CircuitBreaker` est placé sur un bean Spring dédié (`StatsService`) pour que le proxy AOP l'intercepte correctement.

- **CircuitBreaker** : s'ouvre après 50% d'échecs sur 3 appels minimum
- **Retry** : 2 tentatives avec 500ms d'attente
- **Fallback** : retourne `playersCount: -1` si Player Service est indisponible

Test du fallback :
```bash
# Docker Compose
docker compose stop player-service
curl http://localhost:8090/stats/1
# → { "partyName": "...", "gameType": "...", "playersCount": -1 }

# Kubernetes
kubectl scale deployment player-service -n gamenight --replicas=0
curl http://localhost:30095/stats/1
# → { "partyName": "...", "gameType": "...", "playersCount": -1 }
```

---

## Bonus

- **API Gateway** : Spring Cloud Gateway exposant tous les services sur un point d'entrée unique (port 8090 / 30095 en K8s)
- **HorizontalPodAutoscaler** : mise à l'échelle automatique du party-service (1 à 3 replicas selon CPU)

---

## Commits Git

```bash
git commit -m "Init project structure"
git commit -m "Add Eureka server"
git commit -m "Implement party-service and player-service"
git commit -m "Add stats-service with CircuitBreaker and Retry"
git commit -m "Add monitoring with Prometheus and Grafana"
git commit -m "Deploy all services on Kubernetes"
git commit -m "Add architecture diagram"
git commit -m "Add automated deployment and validation scripts"
```