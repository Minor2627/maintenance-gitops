# Maintenance – GitOps

Deze repository bevat de gewenste configuratie voor de Maintenance-services op
Inholland OKD: Sensor Health, de PLC Phase Tracker, Degradation Processor,
RUL Inference Service, Alert Service, Model Registry, Maintenance DB en
Maintenance API. Argo CD houdt het cluster in
overeenstemming met Git: pas configuratie daarom in deze repository aan en push
de wijziging, in plaats van workloadresources handmatig in het cluster te
wijzigen.

## Repositorystructuur

- `kustomization.yaml` – startpunt voor de PaaS-bootstrap; registreert de Argo
  CD-Application uit `argocd/`.
- `argocd/` – Argo CD-Applications, één per namespace.
- `envs/inholland-okd/dev/` – alle component-overlays die in de dev-namespace
  worden uitgerold.
- `k8s/<service>/base/` – basisresources voor de service.
- `k8s/<service>/overlays/inholland-okd/dev/` – configuratie voor de
  ontwikkelomgeving op Inholland OKD.
- `k8s/maintenance-degradation-processor/` – basisresources en dev-configuratie
  voor de Degradation Processor.
- Kafka-cluster `event-bus` en topics worden beheerd in
  `Minor2627/data-layer-gitops`; deze repository configureert de Maintenance-
  services als clients van die cluster.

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

De Application `group2-slowmill-dev` rolt `envs/inholland-okd/dev/` uit. Voeg
nieuwe componenten toe aan de Kustomization in die map. Voeg alleen een nieuwe
Application toe aan `argocd/` en de root-`kustomization.yaml` als er een nieuwe
namespace bijkomt. Pas Applications in Git aan; pas ze niet handmatig toe met
`oc` en maak geen duplicaat aan. Push wijzigingen naar de branch die bootstrap
volgt (`main`). Automatische synchronisatie, pruning en self-heal zijn
ingeschakeld. Pruning verwijdert resources die uit de Git-configuratie zijn
verwijderd; controleer wijzigingen daarom vóór het pushen.

Controleer na het pushen eerst of `paas-bootstrap` de Application heeft
gesynchroniseerd. Controleer daarna ook de synchronisatie- en gezondheidsstatus
van de child-Application; een geslaagde bootstrap-sync garandeert niet dat de
service zelf gezond is. Bijvoorbeeld:

```sh
oc get applications.argoproj.io -n group2-slowmill-argocd
oc describe applications.argoproj.io group2-slowmill-dev -n group2-slowmill-argocd
oc get deployment,service,pods -n group2-slowmill-dev
```

Gebruik de OpenShift-console in de Developer-perspectief en selecteer
`group2-slowmill-argocd` om de Application- en synchronisatiestatus te bekijken.
Bij een mislukte uitrol: controleer de project- en namespacewaarden, de
repository en branch, het overlay-pad, de imagebeschikbaarheid en de
foutmeldingen van de Application.

## Workloads, netwerk en resources

De Sensor Health-service draait als Deployment met één replica. Er is geen
Kubernetes-Service, OpenShift `Route` of Kubernetes `Ingress`; de container is
niet via een vast intern adres of vanaf het internet bereikbaar. De container
luistert op poort `8080`; readiness- en liveness-probes controleren het
`/`-endpoint rechtstreeks op de pod. CPU- en geheugenaanvragen en -limieten
zijn ingesteld in de Deployment.

De Degradation Processor draait als één Deployment-replica en verwerkt
telemetrie op de achtergrond. De HTTP-`/`-endpoint wordt alleen voor probes
gebruikt; er is geen Service, Route of Ingress nodig. Kafka-verkeer is beperkt
tot de pods van Sensor Health en Degradation Processor.

De HPA's in `envs/inholland-okd/dev/autoscaling.yaml` schalen alle Deployments
op basis van gemiddeld CPU-gebruik: minimaal 1, maximaal 10 replicas en een
doelwaarde van 70% van de aangevraagde CPU. Hiervoor moet de cluster
`metrics.k8s.io` aanbieden; Argo CD negeert `spec.replicas` zodat het de
HPA-instelling niet terugdraait. Horizontaal schalen maakt services met
in-memory toestand of een single-writer/single-partition-ontwerp niet vanzelf
veilig schaalbaar; extra replicas kunnen daar duplicaten of ongebruikte workers
opleveren. De Model Registry gebruikt bovendien een `ReadWriteOnce`-volume.

## Containerimage en GHCR-secret

De Sensor Health-service wordt als containerimage gepubliceerd in
`ghcr.io/minor2627/maintenance-sensor-health`. De CI-workflow van de
service-repository bouwt en publiceert images met de commit-SHA als tag. De
dev-overlay gebruikt `latest`; controleer of de image is gepubliceerd en het
pakket voor de cluster beschikbaar is.

De Degradation Processor gebruikt
`ghcr.io/minor2627/maintenance-degradation-processor`; de CI-workflow publiceert
zowel `latest` als een commit-SHA-tag. De dev-overlay gebruikt `latest`.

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
| `Kafka__BootstrapServers` | `event-bus-kafka-bootstrap.group7-slowmill-dev.svc.cluster.local:9092` |
| `Kafka__GroupId` | `sensor-health` |
| `Kafka__PhaseTopic` | `maintenance.phase-changes.v1` |
| `Kafka__DataTopic` | `maintenance.sensor-status.v1` |
| `Kafka__AlertsTopic` | `alerts.v1` |
| `Kafka__DeadLetterTopic` | `maintenance.dlq` |

Kafka wordt gehost door `event-bus` in `Minor2627/data-layer-gitops`, namespace
`group7-slowmill-dev`. De bootstrap-service is
`event-bus-kafka-bootstrap.group7-slowmill-dev.svc.cluster.local:9092`. De
listener is intern en zonder TLS; de NetworkPolicy van de Kafka-cluster staat
verkeer vanuit `group2-slowmill-dev` toe. Maintenance-topics worden samen met
de andere event-bus-topics beheerd in
`Minor2627/data-layer-gitops/k8s/kafka-topics/base/`.

De Degradation Processor gebruikt deze configuratie:

| Omgevingsvariabele | Waarde |
|---|---|
| `Kafka__BootstrapServers` | `event-bus-kafka-bootstrap.group7-slowmill-dev.svc.cluster.local:9092` |
| `Kafka__GroupId` | `degradation-processor` |
| `Kafka__TelemetryTopic` | `maintenance.sensor-status.v1` |
| `Kafka__AlertsTopic` | `alerts.v1` |
| `Kafka__BiofoulingStateTopic` | `maintenance.biofouling-state.v1` |
| `Kafka__CorrosionStateTopic` | `maintenance.corrosion-state.v1` |
| `Kafka__OilDegradationStateTopic` | `maintenance.oil-degradation-state.v1` |
| `Kafka__SealWearStateTopic` | `maintenance.seal-wear-state.v1` |
| `Kafka__MinerAccumulatorStateTopic` | `maintenance.miner-accumulator-state.v1` |
| `Kafka__DegradationTopic` | `maintenance.degradation-estimates.v1` |

De Maintenance-topics voor degradatiestatus en -schattingen staan eveneens in
de topic-Kustomization van `data-layer-gitops`. De gedeelde event-bus gebruikt
één broker/controller en één replica per topic; dit biedt geen hoge
beschikbaarheid. De services gebruiken de interne PLAINTEXT-listener zonder
Kafka-authenticatie.

Voer de overstap gefaseerd uit: synchroniseer eerst `data-layer-gitops`, zodat
de topics op `event-bus` bestaan. Deploy daarna tijdelijk een Maintenance-revisie
waarin de lokale `kafka-topics` uit de environment-Kustomization zijn verwijderd,
maar de lokale Kafka-cluster nog bestaat. Wacht tot de oude KafkaTopics door de
lokale topic-operator zijn verwijderd; deploy daarna deze eindconfiguratie. De
berichten en consumer offsets van de oude cluster worden niet overgezet; de
Maintenance-topics op `event-bus` beginnen leeg.

## Wijzigingen controleren

Bij een pull request en bij een push naar `main` voert GitHub Actions een
Kustomize-build uit voor alle overlays, de environment-Kustomization en de
root-Application, gevolgd door
strikte manifestvalidatie met kubeconform en Kubernetes- en CRD-schema's.
Render de environment-Kustomization ook lokaal vóór je een wijziging pusht.
`oc apply` op
workloadmanifests is niet de uitrolmethode; gebruik Git en Argo CD.

```sh
oc kustomize envs/inholland-okd/dev
oc apply --dry-run=server -k envs/inholland-okd/dev
```

De server-side dry-run controleert de manifests tegen het cluster en de
beschikbare API-resources, waaronder de SealedSecret-CRD. Hij slaat niets op.

## PLC Phase Tracker

Application `group2-slowmill-dev`, resources in
`k8s/maintenance-phase-tracker/`. Image `ghcr.io/minor2627/maintenance-phase-tracker`;
de CI van `Minor2627/Maintenance-Phase-Tracker` pusht het bij een push naar `main`
of een handmatige run met de commit-SHA als tag. Werk `newTag` in de dev-overlay bij
om een nieuwe versie uit te rollen.

- Eén replica met `strategy: Recreate`: de fase per converter staat in het geheugen
  van één proces. Er is geen Service; niets roept de phase tracker aan.
- Probes: `/health/live` (proces en telemetrie-listener) en `/health/ready`. De
  startup-probe geeft het herstel uit het fase-topic bij het opstarten tot 2,5 minuut.
- De root-filesystem is read-only; `/tmp` is een `emptyDir`.
- De `ghcr-pull`-Secret komt van de gedeelde `group2-slowmill-dev`-Application.

Kafka-instellingen staan in de ConfigMap van de dev-overlay:

| Instelling | Waarde |
|---|---|
| `KAFKA_ENABLED` | `false` (zie hieronder) |
| `KAFKA_BOOTSTRAP_SERVERS` | `event-bus-kafka-bootstrap.group7-slowmill-dev.svc.cluster.local:9092` |
| `KAFKA_SECURITY_PROTOCOL` | `PLAINTEXT` |
| `TELEMETRY_TOPIC` | telemetrie-topic van de PLC (nog niet gezet) |
| `PHASE_TOPIC` | `maintenance.phase-changes.v1` |
| `LOG_LEVEL` | `INFO` |

Kafka staat voorlopig uit (`KAFKA_ENABLED=false`): de service start en logt bij het
opstarten `Kafka is disabled ... no telemetry is consumed`. Zet `KAFKA_ENABLED=true`
en `TELEMETRY_TOPIC` zodra het telemetrie-topic bestaat.

Eisen aan de broker: beide topics bestaan vóór de start (de service maakt ze niet
aan en stopt anders), `maintenance.phase-changes.v1` heeft `cleanup.policy=compact`,
en transacties werken. Bij één broker betekent dat
`transaction.state.log.replication.factor=1` en `transaction.state.log.min.isr=1`.
Een Kafka-login (SASL) gaat in een Secret `maintenance-phase-tracker` met
`SPRING_KAFKA_PROPERTIES_SASL_MECHANISM` en `SPRING_KAFKA_PROPERTIES_SASL_JAAS_CONFIG`.

## RUL Inference Service, Alert Service en Model Registry

Elke service is een component van de gedeelde Application en heeft dezelfde
opbouw als Sensor Health:
`k8s/<service>/base/` en `k8s/<service>/overlays/inholland-okd/dev/`.

| Component | Resources | Image |
|---|---|---|
| RUL Inference Service | `k8s/maintenance-rul-inference-service/` | `ghcr.io/minor2627/maintenance-rul-inference-service` |
| Alert Service | `k8s/alert-service/` | `ghcr.io/minor2627/alert-service` |
| Model Registry | `k8s/maintenance-model-registry/` | `ghcr.io/minor2627/maintenance-model-registry` |

De CI van elke service-repository pusht het image bij een push naar `main`, met de
commit-SHA en `latest` als tag. De images bestaan dus pas nadat de pull request van
de service is gemerged. De `ghcr-pull`-Secret wordt door de gedeelde
`group2-slowmill-dev`-Application beheerd. De root-filesystem is read-only;
`/tmp` is een `emptyDir`.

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
voorspellingen op `maintenance.rul-forecasts.v1` en `RULBreach`-alerts op `alerts.v1`.
De service schrijft niet in de database: de DB writer van Maintenance-DB slaat de
voorspellingen op. De login in `DATABASE_URL` heeft alleen leesrollen
(`registry_reader`, `phase_reader`, `fatigue_reader`, `rul_reader`). Probes:
`/health/live` en `/health/ready`.

| Instelling | Waarde |
|---|---|
| `KAFKA_BOOTSTRAP_SERVERS` | `event-bus-kafka-bootstrap.group7-slowmill-dev.svc.cluster.local:9092` |
| `KAFKA_SECURITY_PROTOCOL` | `PLAINTEXT` |
| `ALERTS_TOPIC` | `alerts.v1` |
| `RUL_FORECASTS_TOPIC` | `maintenance.rul-forecasts.v1` |
| `MODEL_SOURCE` | `builtin` (het ingebouwde trendmodel; de Model Registry wordt niet aangeroepen) |

### Alert Service

Leest `alerts.v1` en `maintenance.phase-changes.v1` en verstuurt e-mail. Eén replica:
de deduplicatie staat in het geheugen. Probes: `/health/live` en `/health/ready`.

| Instelling | Waarde |
|---|---|
| `KAFKA_BOOTSTRAP_SERVERS` | `event-bus-kafka-bootstrap.group7-slowmill-dev.svc.cluster.local:9092` |
| `KAFKA_SECURITY_PROTOCOL` | `PLAINTEXT` |
| `GROUP_ID` | `alert-service` |
| `KAFKA_AUTO_OFFSET_RESET` | `latest` |
| `ALERTS_TOPIC` | `alerts.v1` |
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
Model Registry-overlay uit `envs/inholland-okd/dev/kustomization.yaml`. Eén
replica met `strategy: Recreate`, een PVC van 2Gi (`berry-storage-block`) voor
de artifacts en een database `mlflow` op PostgreSQL. MLflow heeft geen
authenticatie: de NetworkPolicy laat alleen de RUL Inference Service toe;
beheerders gebruiken `oc port-forward`.

### Gedeelde resources

- De NetworkPolicy voor `event-bus` staat in de Kafka-overlay van
  `Minor2627/data-layer-gitops` en laat de namespace `group2-slowmill-dev` toe.
- `maintenance.phase-changes.v1` is niet gewijzigd. De Alert Service werkt zonder
  compaction: hij leest alleen nieuwe berichten (`KAFKA_AUTO_OFFSET_RESET=latest`)
  en bouwt geen toestand op uit het topic.
- Het topic `maintenance.rul-forecasts.v1` staat nu bij de event-bus-topics in
  `Minor2627/data-layer-gitops`; het blijft bewust zonder compaction, omdat de
  key het converter-id is en compaction anders per converter maar één onderdeel
  bewaart.
- De Maintenance-DB en DB writer staan in `k8s/maintenance-db/`. De DB writer
  slaat de voorspellingen op in PostgreSQL; de topic en de writer zijn opgenomen
  in de GitOps-configuratie.

```sh
oc kustomize k8s/maintenance-rul-inference-service/overlays/inholland-okd/dev
oc kustomize k8s/alert-service/overlays/inholland-okd/dev
oc kustomize k8s/maintenance-model-registry/overlays/inholland-okd/dev
oc kustomize envs/inholland-okd/dev
```

## Maintenance DB

Application `group2-slowmill-dev`, resources in `k8s/maintenance-db/`:

- **PostgreSQL 17**: CloudNativePG-`Cluster` `maintenance-db`, één instance, opslag op
  `berry-storage-block`. Er zijn geen back-ups. De Cluster heeft `Prune=false`: Argo CD
  verwijdert de database niet als het bestand uit Git verdwijnt.
- **Job `maintenance-db-migrate`**: wacht op de database, draait de migrator en maakt
  daarna de logins `maintenance_api` en `maintenance_db_writer` met hun groepsrollen aan
  (`logins.sql`). De Job is een Argo CD Sync-hook en draait bij elke sync opnieuw. Een
  PreSync-hook kan niet: bij de eerste sync bestaat de database dan nog niet.
- **Deployment `maintenance-db-writer`**: schrijft de Kafka-topics in de database en start
  na de Job. Geweigerde berichten staan in `maintenance.db-writer.dlq`.

CloudNativePG genereert het wachtwoord in Secret `maintenance-db-app`; er is dus geen
SealedSecret nodig. De drie logins delen dat wachtwoord. Dat is alleen bedoeld voor dev: wie
de Secret kan lezen, kan ook als `maintenance_migrator` inloggen. Geef elke login daarbuiten
een eigen Secret.

`Migrator__Seed` staat op `false`, dus de database heeft geen converters en onderdelen. Met
`true` laadt de Job de SM-01-voorbeelddata; terug naar `false` verwijdert die niet.

De leesrechten van `maintenance_api_signoff_reader` komen pas bij een sync van deze
Application ná de eerste start van de API, want de API maakt die tabellen aan.

## Maintenance API

Application `group2-slowmill-dev`, resources in `k8s/maintenance-api/`. Intern
bereikbaar op `maintenance-api.group2-slowmill-dev.svc.cluster.local:80`; er is geen Route.

- De API past bij het opstarten zijn eigen EF-migration toe (schema `maintenance_api`). Tot
  de Job van de Maintenance DB klaar is, herstart de pod.
- `AzureAd__TenantId`, `AzureAd__ClientId` en `AzureAd__Audience` zijn placeholders, omdat de
  Entra ID-app-registratie nog niet bestaat. De API start en de health-endpoints werken,
  maar elk verzoek onder `/api/v1` krijgt 401 tot de echte waarden in de dev-overlay staan.

De Deploy-workflows van `Minor2627/Maintenance-API` en `Minor2627/Maintenance-DB` werken
`newTag` in deze overlays bij. Ze hebben daarvoor het repository-secret `GITOPS_TOKEN` nodig
(fine-grained token met Contents read/write op deze repository). De migrator en de writer
krijgen altijd dezelfde tag.
