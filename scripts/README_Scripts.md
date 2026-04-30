# GameNight — Instructions pour le correcteur

## Prérequis à installer avant de lancer le script

| Outil | Version | Lien |
|-------|---------|------|
| Java | 17 | https://adoptium.net |
| Maven | 3.8+ | https://maven.apache.org |
| Docker Desktop | dernière | https://www.docker.com/products/docker-desktop |
| kubectl | inclus dans Docker Desktop | — |

> **Important** : Dans Docker Desktop, aller dans **Settings → Kubernetes → Enable Kubernetes** et cliquer **Apply & Restart**.

---

## Lancement (une seule commande)

### Windows (PowerShell)

```powershell
pwsh -ExecutionPolicy Bypass -File scripts\run-windows.ps1
```

Ou clic droit sur `scripts/run-windows.ps1` → **Exécuter avec PowerShell**.

### Mac / Linux

```bash
chmod +x scripts/run-mac.sh
./scripts/run-mac.sh
```

---

## Ce que fait le script automatiquement

1. Vérifie les prérequis (Java 17, Maven, Docker, kubectl, cluster K8s)
2. Build Maven de tous les services (`-DskipTests`)
3. Build des images Docker
4. Déploie sur Kubernetes (`kubectl apply`)
5. Attend que tous les pods soient `1/1 Running`
6. Valide chaque critère du barème :
   - **[8pts]** Party / Player / Stats services
   - **[4pts]** CircuitBreaker + Retry + Fallback
   - **[4pts]** Prometheus + métriques
   - **[3pts]** Kubernetes — pods Running
   - **[+2pts]** API Gateway + HPA (bonus)
7. Affiche le score final et les URLs

---

## URLs accessibles après déploiement

| Service | URL |
|---------|-----|
| Eureka | http://localhost:30099 |
| API Gateway | http://localhost:30095 |
| Prometheus | http://localhost:30091 |
| Grafana | http://localhost:30092 (admin/admin) |

---

## Test manuel rapide (optionnel)

```bash
# Créer une soirée
curl -X POST http://localhost:30095/parties \
  -H "Content-Type: application/json" \
  -d '{"name":"Poker Night","gameType":"POKER","date":"2026-06-15"}'

# Inscrire un joueur
curl -X POST http://localhost:30095/players \
  -H "Content-Type: application/json" \
  -d '{"partyId":1,"playerName":"Alice"}'

# Stats
curl http://localhost:30095/stats/1
```
