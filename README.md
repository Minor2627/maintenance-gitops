# Maintenance – GitOps

Deze repository bevat de gewenste configuratie voor de Maintenance-services op
Inholland OKD: Sensor Health en de PLC Phase Tracker. Argo CD houdt het cluster in overeenstemming
met Git: pas configuratie daarom in deze repository aan en push de wijziging,
in plaats van workloadresources handmatig in het cluster te wijzigen.

## Repositorystructuur

- `kustomization.yaml` – startpunt voor de PaaS-bootstrap; registreert de Argo
  CD-Application uit `argocd/`.
- `argocd/` – Application-manifesten die aangeven welke omgeving Argo CD uitrolt,
  één per service.
- `k8s/<service>/base/` – basisresources voor de service.
- `k8s/<service>/overlays/inholland-okd/dev/` – configuratie voor de
  ontwikkelomgeving op Inholland OKD.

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
[`Minor2627/energy-optimisation-gitops`](https://github.com/Minor2627/energy-optimisation-gitops/tree/main/k8s/shared/ghcr-pull),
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
| `Kafka__BootstrapServers` | `kafka:9092` |
| `Kafka__GroupId` | `sensor-health` |
| `Kafka__PhaseTopic` | `maintenance.phase-changes.v1` |
| `Kafka__DataTopic` | `maintenance.sensor-status.v1` |
| `Kafka__AlertsTopic` | `alerts` |

`kafka:9092` veronderstelt dat de broker in dezelfde namespace onder servicenaam
`kafka` bereikbaar is. Pas `Kafka__BootstrapServers` in de overlay aan als het
brokeradres anders is. De service ondersteunt momenteel geen Kafka-
authenticatieconfiguratie en verwacht een verbinding zonder authenticatie.

## Wijzigingen controleren

Render de overlay vóór je een wijziging pusht. `oc apply` op workloadmanifests
is niet de uitrolmethode; gebruik Git en Argo CD.

```sh
oc kustomize k8s/maintenance-sensor-health/overlays/inholland-okd/dev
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
| `KAFKA_BOOTSTRAP_SERVERS` | `kafka:9092` |
| `KAFKA_SECURITY_PROTOCOL` | `PLAINTEXT` |
| `TELEMETRY_TOPIC` | telemetrie-topic van de PLC (nog niet gezet) |
| `PHASE_TOPIC` | `maintenance.phase-changes.v1` |
| `LOG_LEVEL` | `INFO` |

Kafka staat voorlopig uit (`KAFKA_ENABLED=false`): de service start en logt bij het
opstarten `Kafka is disabled ... no telemetry is consumed`. Zet `KAFKA_ENABLED=true`
en `TELEMETRY_TOPIC` zodra de broker klaar is.

Eisen aan de broker: beide topics bestaan vóór de start (de service maakt ze niet
aan en stopt anders), `maintenance.phase-changes.v1` heeft `cleanup.policy=compact`,
en transacties werken. Bij één broker betekent dat
`transaction.state.log.replication.factor=1` en `transaction.state.log.min.isr=1`.
Een Kafka-login (SASL) gaat in een Secret `maintenance-phase-tracker` met
`SPRING_KAFKA_PROPERTIES_SASL_MECHANISM` en `SPRING_KAFKA_PROPERTIES_SASL_JAAS_CONFIG`.
