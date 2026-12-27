# Maintenance – GitOps

Deze repository bevat de gewenste configuratie voor de Maintenance-services op
Inholland OKD: Sensor Health, de PLC Phase Tracker, Degradation Processor,
Maintenance DB en Maintenance API. Argo CD houdt het cluster in
overeenstemming met Git: pas configuratie daarom in deze repository aan en push
de wijziging, in plaats van workloadresources handmatig in het cluster te
wijzigen.

## Repositorystructuur

- `kustomization.yaml` – startpunt voor de PaaS-bootstrap; registreert de Argo
  CD-Application uit `argocd/`.
- `argocd/` – Application-manifesten die aangeven welke omgeving Argo CD uitrolt,
  één per service.
- `k8s/<service>/base/` – basisresources voor de service.
- `k8s/<service>/overlays/inholland-okd/dev/` – configuratie voor de
  ontwikkelomgeving op Inholland OKD.
- `k8s/maintenance-degradation-processor/` – basisresources en dev-configuratie
  voor de Degradation Processor.
- `k8s/kafka/` – Strimzi Kafka-cluster en de OKD-dev-overlay.
- `k8s/kafka-topics/` – topics die de services gebruiken.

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
| `Kafka__BootstrapServers` | `maintenance-kafka-kafka-bootstrap:9092` |
| `Kafka__GroupId` | `sensor-health` |
| `Kafka__PhaseTopic` | `maintenance.phase-changes.v1` |
| `Kafka__DataTopic` | `maintenance.sensor-status.v1` |
| `Kafka__AlertsTopic` | `alerts` |
| `Kafka__DeadLetterTopic` | `maintenance.dead-letter.v1` |

De `maintenance-kafka-dev`-Application deployt een Strimzi Kafka-cluster in een
eigen brokerpod in `group2-slowmill-dev`. De listener is intern en de
NetworkPolicy staat alleen verbindingen van de pods van Sensor Health, de
Phase Tracker, Degradation Processor, Maintenance API en DB writer toe. De
OKD-overlay gebruikt `berry-storage-block` voor de persistente Kafka-opslag.
De `maintenance-kafka-topics-dev`-Application maakt de topics in
`k8s/kafka-topics/base` aan. Verwijder bij opruimen eerst de topics-Application
en daarna de Kafka-Application.

De Degradation Processor gebruikt deze configuratie:

| Omgevingsvariabele | Waarde |
|---|---|
| `Kafka__BootstrapServers` | `maintenance-kafka-kafka-bootstrap:9092` |
| `Kafka__GroupId` | `degradation-processor` |
| `Kafka__TelemetryTopic` | `maintenance.sensor-status.v1` |
| `Kafka__AlertsTopic` | `alerts` |
| `Kafka__BiofoulingStateTopic` | `maintenance.biofouling-state.v1` |
| `Kafka__CorrosionStateTopic` | `maintenance.corrosion-state.v1` |
| `Kafka__OilDegradationStateTopic` | `maintenance.oil-degradation-state.v1` |
| `Kafka__SealWearStateTopic` | `maintenance.seal-wear-state.v1` |
| `Kafka__MinerAccumulatorStateTopic` | `maintenance.miner-accumulator-state.v1` |
| `Kafka__DegradationTopic` | `maintenance.degradation-estimates.v1` |

De `maintenance-kafka-topics-dev`-Application beheert de topics voor
degradatiestatus en -schattingen. Verwijder bij opruimen eerst de
topics-Application en daarna de Kafka-Application.

De Strimzi-operator moet in het cluster beschikbaar zijn. Kafka gebruikt één
broker/controller en één replica per topic, passend bij deze ontwikkelomgeving;
dit is geen configuratie voor hoge beschikbaarheid. De service ondersteunt
momenteel geen Kafka-authenticatie en verwacht een verbinding zonder
authenticatie.

## Wijzigingen controleren

Bij een pull request en bij een push naar `main` voert GitHub Actions een
Kustomize-build uit voor alle overlays en de root-Application, gevolgd door
strikte manifestvalidatie met kubeconform en Kubernetes- en CRD-schema's.
Render de overlay ook lokaal vóór je een wijziging pusht. `oc apply` op
workloadmanifests is niet de uitrolmethode; gebruik Git en Argo CD.

```sh
oc kustomize k8s/maintenance-sensor-health/overlays/inholland-okd/dev
oc kustomize k8s/maintenance-db/overlays/inholland-okd/dev
oc kustomize k8s/maintenance-api/overlays/inholland-okd/dev
oc kustomize k8s/maintenance-degradation-processor/overlays/inholland-okd/dev
oc kustomize k8s/kafka/overlays/inholland-okd/dev
oc kustomize k8s/kafka-topics/overlays/inholland-okd/dev
oc apply --dry-run=server -k k8s/maintenance-sensor-health/overlays/inholland-okd/dev
```

De server-side dry-run controleert de manifests tegen het cluster en de
beschikbare API-resources, waaronder de SealedSecret-CRD. Hij slaat niets op.

## PLC Phase Tracker

Application `maintenance-phase-tracker-dev-deploy`, resources in
`k8s/maintenance-phase-tracker/`. Image `ghcr.io/minor2627/maintenance-phase-tracker`;
de CI van `Minor2627/Maintenance-Phase-Tracker` pusht het bij een push naar `main`
of een handmatige run met de commit-SHA als tag. Werk `newTag` in de dev-overlay bij
om een nieuwe versie uit te rollen.

- Eén replica met `strategy: Recreate`: de fase per converter staat in het geheugen
  van één proces. Er is geen Service; niets roept de phase tracker aan.
- Probes: `/health/live` (proces en telemetrie-listener) en `/health/ready`. De
  startup-probe geeft het herstel uit het fase-topic bij het opstarten tot 2,5 minuut.
- De root-filesystem is read-only; `/tmp` is een `emptyDir`.
- De `ghcr-pull`-Secret komt van de Sensor Health-Application in dezelfde namespace;
  verplaats de SealedSecret-verwijzing hierheen of naar een gedeelde Application als
  die verdwijnt.

Kafka-instellingen staan in de ConfigMap van de dev-overlay:

| Instelling | Waarde |
|---|---|
| `KAFKA_ENABLED` | `false` (zie hieronder) |
| `KAFKA_BOOTSTRAP_SERVERS` | `maintenance-kafka-kafka-bootstrap:9092` |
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

## Maintenance DB

Application `maintenance-db-dev-deploy`, resources in `k8s/maintenance-db/`:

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

Application `maintenance-api-dev-deploy`, resources in `k8s/maintenance-api/`. Intern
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
