# Maintenance Sensor Health – GitOps

Deze repository bevat de gewenste configuratie voor de Maintenance Sensor
Health-service op Inholland OKD. Argo CD houdt het cluster in overeenstemming
met Git: pas configuratie daarom in deze repository aan en push de wijziging,
in plaats van workloadresources handmatig in het cluster te wijzigen.

## Repositorystructuur

- `kustomization.yaml` – startpunt voor de PaaS-bootstrap; registreert de Argo
  CD-Application uit `argocd/`.
- `argocd/` – Application-manifesten die aangeven welke omgeving Argo CD uitrolt.
- `k8s/maintenance-sensor-health/base/` – basisresources voor de service.
- `k8s/maintenance-sensor-health/overlays/inholland-okd/dev/` – configuratie
  voor de ontwikkelomgeving op Inholland OKD.
- `k8s/kafka/` – Strimzi Kafka-cluster en de OKD-dev-overlay.
- `k8s/kafka-topics/` – topics die de health-service gebruikt.

## Uitrollen met Argo CD

De PaaS-definitie van groep 2 moet de `argocd`-mogelijkheid hebben ingeschakeld,
met `custom_fields.git_url` ingesteld op deze repository. De repository moet
publiek leesbaar zijn voor de gedeelde Argo CD-instance. De PaaS-bootstrap leest
de `kustomization.yaml` in de root en maakt daarmee de Application aan.

De Application staat in namespace `group2-slowmill-argocd`, gebruikt project
`paas-group2-slowmill` en rolt uit naar `group2-slowmill-dev`. Deze waarden
moeten overeenkomen met de bootstrap-Application en de door de PaaS aangemaakte
namespaces en het AppProject. Controleer die waarden in OpenShift als de
omgeving afwijkt.

Bootstrap beheert de Application vanuit Git. Voeg nieuwe Applications toe aan
`argocd/` én vermeld ze in de root-`kustomization.yaml`. Pas bestaande
Applications in Git aan; pas ze niet handmatig toe met `oc` en maak geen
duplicaat aan. Push wijzigingen naar de branch die bootstrap volgt (`main`).
Automatische synchronisatie, pruning en self-heal zijn ingeschakeld. Pruning
verwijdert resources die uit de Git-configuratie zijn verwijderd; controleer
wijzigingen daarom vóór het pushen.

Controleer na het pushen eerst of `paas-bootstrap` de Application heeft
gesynchroniseerd. Controleer daarna ook de synchronisatie- en gezondheidsstatus
van de child-Application; een geslaagde bootstrap-sync garandeert niet dat de
service zelf gezond is. Bijvoorbeeld:

```sh
oc get applications.argoproj.io -n group2-slowmill-argocd
oc describe applications.argoproj.io maintenance-sensor-health-dev-deploy -n group2-slowmill-argocd
oc get deployment,service,pods -n group2-slowmill-dev
```

Gebruik de OpenShift-console in de Developer-perspectief en selecteer
`group2-slowmill-argocd` om de Application- en synchronisatiestatus te bekijken.
Bij een mislukte uitrol: controleer de project- en namespacewaarden, de
repository en branch, het overlay-pad, de imagebeschikbaarheid en de
foutmeldingen van de Application.

## Service, netwerk en resources

De basis bevat een Deployment met één replica en een interne `ClusterIP`-Service.
Er is bewust geen OpenShift `Route` of Kubernetes `Ingress`: de service is niet
vanaf het internet bereikbaar. Andere pods in de cluster kunnen de HTTP-service
bereiken via `maintenance-sensor-health.group2-slowmill-dev.svc.cluster.local:80`.
De container luistert op poort `8080`; readiness- en liveness-probes controleren
het `/`-endpoint. CPU- en geheugenaanvragen en -limieten zijn ingesteld in de
Deployment.

## Containerimage en GHCR-secret

De service wordt als containerimage gepubliceerd in
`ghcr.io/minor2627/maintenance-sensor-health`. De CI-workflow van de
service-repository bouwt en publiceert images met de commit-SHA als tag. De
dev-overlay pint een specifieke tag; werk die bij wanneer een nieuwe
serviceversie moet worden uitgerold. De gekozen image-tag moet al gepubliceerd
zijn en het pakket moet voor de cluster beschikbaar zijn.

De Deployment verwijst naar de image-pull-secret `ghcr-pull`. De dev-overlay
haalt de publieke SealedSecret-basis rechtstreeks uit
[`Minor2627/energy-optimisation-gitops`](https://github.com/Minor2627/energy-optimisation-gitops/tree/main/deploy/shared/ghcr-pull),
branch `main`. Kustomize haalt dit manifest op tijdens het renderen. De
clusterbrede SealedSecret kan door de controller worden ontsleuteld; Kubernetes
maakt de resulterende Secret in `group2-slowmill-dev` aan. De versleutelde
secret is volgens de metadata geldig tot en met 2027-02-28; regel vóór die
datum een rotatie in de bronrepository.

Controleer of de Secret bestaat zonder de inhoud of credentials te tonen:

```sh
oc get secret ghcr-pull -n group2-slowmill-dev
```

De externe SealedSecret-manifestbron moet publiek bereikbaar blijven. Als de
bronbranch of het pad verandert, werk dan de resourceverwijzing in de dev-overlay
bij.

## Kafka-configuratie

De dev-overlay configureert de volgende instellingen via een gegenereerde
ConfigMap:

| Instelling | Waarde |
|---|---|
| `Kafka__BootstrapServers` | `maintenance-kafka-kafka-bootstrap:9092` |
| `Kafka__GroupId` | `sensor-health` |
| `Kafka__PhaseTopic` | `maintenance.phase-changes.v1` |
| `Kafka__DataTopic` | `maintenance.sensor-status.v1` |
| `Kafka__AlertsTopic` | `alerts` |

De `maintenance-kafka-dev`-Application deployt een Strimzi Kafka-cluster in een
eigen brokerpod in `group2-slowmill-dev`. De listener is intern en de
NetworkPolicy staat alleen verbindingen van de health-servicepod toe. De
OKD-overlay gebruikt `berry-storage-block` voor de persistente Kafka-opslag.
De `maintenance-kafka-topics-dev`-Application maakt de drie hierboven
geconfigureerde topics aan. Verwijder bij opruimen eerst de topics-Application
en daarna de Kafka-Application.

De Strimzi-operator moet in het cluster beschikbaar zijn. Kafka gebruikt één
broker/controller en één replica per topic, passend bij deze ontwikkelomgeving;
dit is geen configuratie voor hoge beschikbaarheid. De service ondersteunt
momenteel geen Kafka-authenticatie en verwacht een verbinding zonder
authenticatie.

## Wijzigingen controleren

Render de overlay vóór je een wijziging pusht. `oc apply` op workloadmanifests
is niet de uitrolmethode; gebruik Git en Argo CD.

```sh
oc kustomize k8s/maintenance-sensor-health/overlays/inholland-okd/dev
oc kustomize k8s/kafka/overlays/inholland-okd/dev
oc kustomize k8s/kafka-topics/overlays/inholland-okd/dev
oc apply --dry-run=server -k k8s/maintenance-sensor-health/overlays/inholland-okd/dev
```

De server-side dry-run controleert de manifests tegen het cluster en de
beschikbare API-resources, waaronder de SealedSecret-CRD. Hij slaat niets op.

## RUL Inference Service, Alert Service en Model Registry

Elke service heeft een eigen Application en dezelfde opbouw als Sensor Health:
`k8s/<service>/base/` en `k8s/<service>/overlays/inholland-okd/dev/`.

| Application | Resources | Image |
|---|---|---|
| `maintenance-rul-inference-service-dev-deploy` | `k8s/maintenance-rul-inference-service/` | `ghcr.io/minor2627/maintenance-rul-inference-service` |
| `alert-service-dev-deploy` | `k8s/alert-service/` | `ghcr.io/minor2627/alert-service` |
| `maintenance-model-registry-dev-deploy` | `k8s/maintenance-model-registry/` | `ghcr.io/minor2627/maintenance-model-registry` |

De CI van elke service-repository pusht het image bij een push naar `main`, met de
commit-SHA en `latest` als tag. De images bestaan dus pas nadat de pull request van
de service is gemerged. De `ghcr-pull`-Secret komt van de Sensor
Health-Application in dezelfde namespace; deze Applications verwijzen er alleen
naar. De root-filesystem is read-only; `/tmp` is een `emptyDir`.

### Secrets

Er staan geen secrets in Git. Maak ze aan in `group2-slowmill-dev` (of lever ze
als SealedSecret) vóórdat de Application wordt gesynchroniseerd:

| Secret | Sleutels | Verplicht |
|---|---|---|
| `maintenance-rul-inference-service` | `DATABASE_URL` (`postgresql://rul_inference:<wachtwoord>@<host>:5432/maintenance`) | ja; zonder Secret start de pod niet |
| `alert-service` | `SMTP_USERNAME`, `SMTP_PASSWORD` | nee; alleen bij een echte SMTP-server met login (niet bij Mailpit) |
| `maintenance-model-registry` | `MLFLOW_BACKEND_STORE_URI` (`postgresql://mlflow:<wachtwoord>@<host>:5432/mlflow`) | ja; zonder Secret start de pod niet |

### RUL Inference Service

Leest schade en fasehistorie uit PostgreSQL (Maintenance-DB) en publiceert de
voorspellingen op `maintenance.rul-forecasts.v1` en `RULBreach`-alerts op `alerts`.
De service schrijft niet in de database: de DB writer van Maintenance-DB slaat de
voorspellingen op. De login in `DATABASE_URL` heeft alleen leesrollen
(`registry_reader`, `phase_reader`, `fatigue_reader`, `rul_reader`). Probes:
`/health/live` en `/health/ready`.

| Instelling | Waarde |
|---|---|
| `KAFKA_BOOTSTRAP_SERVERS` | `maintenance-kafka-kafka-bootstrap:9092` |
| `KAFKA_SECURITY_PROTOCOL` | `PLAINTEXT` |
| `ALERTS_TOPIC` | `alerts` |
| `RUL_FORECASTS_TOPIC` | `maintenance.rul-forecasts.v1` |
| `MODEL_SOURCE` | `builtin` (het ingebouwde trendmodel; de Model Registry wordt niet aangeroepen) |

### Alert Service

Leest `alerts` en `maintenance.phase-changes.v1` en verstuurt e-mail. Eén replica:
de deduplicatie staat in het geheugen. Probes: `/health/live` en `/health/ready`.

| Instelling | Waarde |
|---|---|
| `KAFKA_BOOTSTRAP_SERVERS` | `maintenance-kafka-kafka-bootstrap:9092` |
| `KAFKA_SECURITY_PROTOCOL` | `PLAINTEXT` |
| `GROUP_ID` | `alert-service` |
| `KAFKA_AUTO_OFFSET_RESET` | `latest` |
| `ALERTS_TOPIC` | `alerts` |
| `PHASE_TOPIC` | `maintenance.phase-changes.v1` |
| `SMTP_HOST`, `SMTP_PORT` | `mailpit`, `1025` |
| `SMTP_STARTTLS` | `false` |
| `MAIL_FROM` | `alerts@slowmill.local` |

De ontvangers staan in `routing.yaml` in de dev-overlay; het zijn voorbeeldadressen
(`example.org`).

#### Mailpit (alleen dev)

De dev-overlay bevat Mailpit (`mailpit.yaml`): een SMTP-server die elke mail van
de Alert Service opvangt en in een web-UI toont. Er wordt niets afgeleverd bij
een echte mailbox, dus de voorbeeldadressen kunnen blijven staan. Service
`mailpit`: SMTP op poort `1025`, web-UI op `8025`. De mails staan in `/tmp` en
zijn weg na een herstart van de pod.

De web-UI bekijken:

```sh
oc port-forward svc/mailpit 8025:8025 -n group2-slowmill-dev
# http://localhost:8025
```

Voor een demo staat onderaan `mailpit.yaml` een Route als voorbeeld
(uitgecommentarieerd). De web-UI heeft geen login en toont elke mail: zet de
Route alleen aan voor de demo.

Een echte SMTP-server is een productie-instelling: zet in de overlay van die
omgeving `SMTP_HOST`, `SMTP_PORT`, `SMTP_STARTTLS=true`, `MAIL_FROM` en de echte
ontvangers in `routing.yaml`, laat `mailpit.yaml` weg en lever een eventuele login
via de Secret `alert-service`.

### Model Registry (optioneel)

MLflow-server, alleen nodig als de RUL Inference Service een geregistreerd model
gebruikt (`MODEL_SOURCE=mlflow` en
`MLFLOW_TRACKING_URI=http://maintenance-model-registry`). Weglaten: haal de
Application uit de root-`kustomization.yaml`. Eén replica met
`strategy: Recreate`, een PVC van 2Gi (`berry-storage-block`) voor de artifacts en
een database `mlflow` op PostgreSQL. MLflow heeft geen authenticatie: de
NetworkPolicy laat alleen de RUL Inference Service toe; beheerders gebruiken
`oc port-forward`.

### Gedeelde resources

- `k8s/kafka/base/kafka-cluster.yaml`: de RUL Inference Service en de Alert
  Service zijn toegevoegd aan `networkPolicyPeers` van de listener; zonder die
  regels kunnen ze de broker niet bereiken. Alle maintenance-pods hebben het label
  `app.kubernetes.io/part-of: maintenance`; één regel op dat label kan de lijst per
  pod vervangen.
- `maintenance.phase-changes.v1` is niet gewijzigd. De Alert Service werkt zonder
  compaction: hij leest alleen nieuwe berichten (`KAFKA_AUTO_OFFSET_RESET=latest`)
  en bouwt geen toestand op uit het topic.
- `k8s/kafka-topics/base/`: het topic `maintenance.rul-forecasts.v1` is toegevoegd
  (zelfde opzet als de bestaande topics). Bewust zonder compaction: de key is het
  converter-id, dus compaction zou per converter maar één onderdeel bewaren.
- Een PostgreSQL-database (Maintenance-DB) en de DB writer van Maintenance-DB zijn
  nodig; beide staan nog niet in deze repository. Zonder de writer komen de
  voorspellingen niet in de database. De writer heeft ook een regel in
  `networkPolicyPeers` nodig, en de overige topics uit
  `Maintenance-DB/deploy/kafka/topics.yaml`.

```sh
oc kustomize k8s/maintenance-rul-inference-service/overlays/inholland-okd/dev
oc kustomize k8s/alert-service/overlays/inholland-okd/dev
oc kustomize k8s/maintenance-model-registry/overlays/inholland-okd/dev
```
