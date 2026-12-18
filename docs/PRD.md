# PRD – Alignment Readiness Checks (PowerShell-module)

18-12-2026

## Context en probleemstelling

We bouwen een PowerShell-module die per klanttenant vaststelt welke baseline-instellingen veilig ingeschakeld kunnen worden, vóórdat we via Inforcer alignen.

Onze baseline tenant is de bron waarvan Inforcer de policies (Tier 0, later Tier 1 en 2) naar klanttenants alignt. Inforcer vergelijkt configuratie, maar weet niet of een klant er klaar voor is. Een Conditional Access-policy die technisch correct is, kan bij een klant gebruikers buitensluiten of processen breken.

Voorbeelden uit de praktijk:

- Admin-accounts met licenties (mailbox, Teams) blokkeren het inschakelen van periodieke herauthenticatie / sign-in frequency voor admins.
- Legacy authenticatie is nog in gebruik (SMTP AUTH door printers/scanners, oude Outlook-clients, IMAP/POP).
- Gebruikers hebben alleen voice (of SMS) als MFA-methode geregistreerd, waardoor een strengere authentication strength ze buitensluit.

Nu worden dit soort zaken handmatig of na een incident ontdekt. De module maakt ze vooraf zichtbaar met een rapport per tenant: wat kan direct aan en wat moet eerst opgelost worden.

## Doelen en non-goals

**Doelen**

1. Een interactief menu in PowerShell waarin je met cijfers kiest welke data je opvraagt of welke actie je uitvoert; resultaat verschijnt direct in de console.
2. Per klanttenant inzicht in wat veilig aan kan: CA-readiness, MFA-registratie, legacy auth, Entra sign-in- en auditlogs, Exchange anti-spam- en forwardinginstellingen.
3. Gerichte opschoonacties (eerst: uitgeschakelde CA-policies verwijderen) waarbij je zelf selecteert wat weg mag, nooit alles tegelijk.
4. Toegang via een app-registratie die de module na één keer aanmelden als klantadmin zelf aanmaakt, beveiligt met een certificaat dat 24 uur geldig is (te verlengen) en weer verwijdert.
5. Nieuwe checks en acties toevoegen is één bestand plus metadata; ze verschijnen automatisch in het menu.
6. Installeren met één sh-script en updaten vanuit de GitHub-repository met één commando.

**Non-goals**

- Geen automatische wijzigingen: elke schrijfactie vraagt om selectie en bevestiging.
- Geen vervanging van Inforcer: de module adviseert en ruimt gericht op, Inforcer alignt.
- Geen dashboard of dataopslag in v1; output is de console (HTML en JSON later).
- Geen koppelingen met andere tools in v1.
- Geen check op de baseline tenant zelf.

## Gebruikers en use cases

| Gebruiker | Use case | Verwachte output |
| --- | --- | --- |
| Engineer die een tenant alignt | Vóór alignment checken wat veilig kan | Rapport met blokkades en acties |
| Engineer bij onboarding | Nulmeting bij een nieuwe klant | Volledig readiness-overzicht als startpunt |
| Collega die de klant informeert | Uitleggen wat er vóór een securityverbetering moet gebeuren | Leesbare HTML-samenvatting |

**Voorbeeldflow**

1. `Start-AlignmentMenu -TenantId contoso.onmicrosoft.com` opent het menu.
2. Optie 1: engineer meldt zich één keer aan als klantadmin; de module maakt app en certificaat (24 uur geldig) aan.
3. Vanaf dat moment werkt de module app-only: optie 12 toont de CA-policies, optie 15 de anti-spam allow lists, optie 16 de forwardinginstellingen.
4. Optie 20 toont de uitgeschakelde CA-policies genummerd; de engineer kiest `2,5`, bevestigt, en alleen die twee worden verwijderd.
5. Optie 4 verwijdert aan het eind de app en het certificaat.

## Authenticatie en toegang

De module maakt per klanttenant een tijdelijke app-registratie aan, draait de checks app-only met een certificaat en verwijdert alles weer na afloop.

**Levenscyclus**

1. Engineer meldt zich één keer delegated aan met een admin-account van de klant (of via GDAP). Dit is alleen nodig voor aanmaken en verwijderen van de app.
2. In die sessie maakt `New-AlignmentApp` een single-tenant app met service principal, kent de applicatierechten toe, geeft admin consent en uploadt de publieke sleutel van een lokaal gegenereerd certificaat.
3. Is de sessie langer nodig, dan verlengt `Update-AlignmentAppCertificate` het certificaat met 24 uur zonder opnieuw als klantadmin aan te melden.
4. Daarna werkt alles app-only via `Connect-AlignmentTenant`: uitlezen en de gekozen acties.
5. `Remove-AlignmentApp` verwijdert roltoewijzing, app en het lokale certificaat.

**Applicatierechten**

- Lezen (Graph): `Policy.Read.All`, `Directory.Read.All`, `AuditLog.Read.All`, `UserAuthenticationMethod.Read.All`, `Reports.Read.All`, `RoleManagement.Read.Directory`.
- Schrijven (Graph): `Policy.ReadWrite.ConditionalAccess`, nodig voor het verwijderen van CA-policies. Alleen toekennen als de engineer bij aanmaken kiest voor de actiemodus (`-EnableActions`).
- Exchange Online: `Exchange.ManageAsApp` plus de Entra-rol Global Reader op de service principal.

**Rechten van de klantadmin bij aanmaken**

Global Administrator volstaat. Minimaal nodig: Application Administrator (app) en Privileged Role Administrator (admin consent en roltoewijzing).

**Beveiliging van de app**

Er komt geen IP-gebonden CA-policy, omdat CA voor workload identities een Workload ID Premium-licentie vereist. De app is beveiligd doordat hij kort bestaat en weinig mag:

- Certificaat standaard 24 uur geldig; daarna werkt de app niet meer.
- Verlengen gaat waar mogelijk zonder klantadmin; anders met een extra klantadmin-login.
- Bij afsluiten vraagt het menu of de app verwijderd moet worden (standaard ja).
- Schrijfrecht op CA alleen met `-EnableActions`.
- Privesleutel niet-exporteerbaar in de Windows-certificaatstore of in de macOS-Keychain; geen client secrets.

**Licentie-afhankelijkheid checks**

Sign-in logs en het registratierapport via Graph vereisen Entra ID P1 in de klanttenant. Zonder P1 valt een check terug op configuratie (bijv. SMTP AUTH aan/uit) in plaats van daadwerkelijk gebruik, en meldt het rapport dat.

## Eerste raamwerk: installatie, update en app-beheer

Het eerste dat we bouwen is het raamwerk rond de checks: installeren, updaten, app-registratie beheren en verbinden. De checks volgen daarna.

Uitgangspunt: je hoeft maar één commando te onthouden, `alignment`. De functies hieronder zijn intern en bereikbaar via het menu; alleen `Start-AlignmentMenu` (alias `alignment`) en `Update-AlignmentReadiness` worden geëxporteerd. Bij het starten controleert het menu de PowerShell-versie en de benodigde modules (`Microsoft.Graph.Authentication`, `ExchangeOnlineManagement`) en biedt aan ontbrekende modules te installeren.

| Functie | Doel | Belangrijkste parameters |
| --- | --- | --- |
| `install.sh` | Module installeren vanuit GitHub | `--version`, `--branch` |
| `Update-AlignmentReadiness` | Nieuwste versie uit de repository installeren | `-Version`, `-Prerelease`, `-KeepOld` |
| `New-AlignmentApp` | App-registratie en certificaat in klanttenant aanmaken | `-TenantId`, `-CertificateValidityHours` (standaard 24), `-EnableActions` |
| `Update-AlignmentAppCertificate` | Certificaat verlengen met nog eens 24 uur, zonder opnieuw aan te melden | `-TenantId`, `-ValidityHours` |
| `Get-AlignmentApp` | Status tonen en achtergebleven apps vinden | `-TenantId` |
| `Remove-AlignmentApp` | Alle aangemaakte objecten opruimen | `-TenantId`, `-WhatIf` |
| `Connect-AlignmentTenant` | App-only verbinden met Graph en Exchange Online | `-TenantId` |
| `Start-AlignmentMenu` | Interactief menu met genummerde opties, uitvoer in de console | `-TenantId` |

**install.sh**

- Controleert of `pwsh` (7.4+) en `curl` aanwezig zijn en meldt anders wat ontbreekt.
- Haalt de laatste release (of de opgegeven versie) van de GitHub-repository op en installeert naar `~/.local/share/powershell/Modules/AlignmentReadiness/<versie>`.
- Installeert `Microsoft.Graph.Authentication` en `ExchangeOnlineManagement` als ze ontbreken.
- Sluit af met een test-`Import-Module` en toont de geïnstalleerde versie.
- Aanroep: `curl -fsSL https://raw.githubusercontent.com/WilfredGen3e/alignmentprereq/main/install.sh | sh`.

**Update-AlignmentReadiness**

- Vergelijkt de lokale `ModuleVersion` met de laatste GitHub-release (tags `vX.Y.Z`).
- Downloadt de release, installeert naast de huidige versie en verwijdert oudere versies, tenzij `-KeepOld`.
- Bij `Import-Module` volgt maximaal één keer per dag een melding als er een nieuwere versie is.

**New-AlignmentApp**

- Controleert eerst of de ingelogde engineer de benodigde rollen heeft.
- Naam `AlignmentReadiness-<yyyyMMdd>` plus een vast herkenningsmerk in het notes-veld, zodat de module alleen eigen objecten verwijdert.
- Certificaat wordt lokaal gegenereerd; alleen de publieke sleutel gaat naar de tenant. Geen client secrets.
- Wacht tot consent en roltoewijzing actief zijn en test de verbinding voordat hij klaarmeldt.
- Certificaat is standaard 24 uur geldig (`-CertificateValidityHours`).
- Slaat tenant-ID, app-ID en certificaat-thumbprint lokaal op voor `Connect-AlignmentTenant`.

**Update-AlignmentAppCertificate**

- Maakt een nieuw certificaat (24 uur) en voegt de publieke sleutel toe via de Graph-methode `addKey` van de app zelf. Daarvoor is het huidige, nog geldige certificaat nodig als bewijs; geen klantadmin.
- Verwijdert daarna het oude certificaat (`removeKey`) en werkt de lokale config bij.
- Lukt dat niet (certificaat verlopen of addKey geweigerd), dan vraagt de module een klantadmin-login en voegt het certificaat zo toe.
- Optie 3 toont de resterende geldigheid; het menu waarschuwt vanaf 1 uur voor afloop.

**Remove-AlignmentApp**

- Volgorde: roltoewijzing, service principal, app (ook permanent uit verwijderde items), lokaal certificaat en config.
- Verwijdert alleen objecten met het herkenningsmerk; ondersteunt `-WhatIf` en `-Confirm`.
- Meldt wat wel en niet verwijderd is, bijvoorbeeld bij ontbrekende rechten.

**Repository**

- Publieke repository [WilfredGen3e/alignmentprereq](https://github.com/WilfredGen3e/alignmentprereq) met branch `main` en releases per tag; code, docs en deze PRD staan daar.
- GitHub Actions: PSScriptAnalyzer, Pester, controle dat manifestversie en tag gelijk zijn, release-zip bouwen.
- Geen tenant-ID’s, certificaten of rapporten in de repo (`.gitignore`).

## Interactief menu

`Start-AlignmentMenu` toont een genummerd menu; je kiest met een cijfer en krijgt het resultaat direct als tabel in de console.

```text
AlignmentReadiness 0.1.0 — contoso.onmicrosoft.com (verbonden via app, certificaat geldig tot 19-12 05:00)

 Toegang
   1. App-registratie aanmaken (eenmalig aanmelden als klantadmin)
   2. Certificaat verlengen (nog 24 uur)
   3. Status app en verbinding
   4. App-registratie verwijderen

 Uitlezen
  10. Sign-in logs (filter op user, app, periode, legacy auth)
  11. Audit logs (filter op activiteit en periode)
  12. Conditional Access-policies (aan / uit / report-only)
  13. MFA-registratie (alleen voice/SMS, geen methode)
  14. Admins met licenties
  15. Anti-spam: toegestane domeinen en adressen
  16. Outbound spam: automatische forwarding
  17. Shared mailboxen: account aan en niet/lang niet ingelogd

 Acties
  20. Uitgeschakelde CA-policies verwijderen (selectie)

 Module
  90. Module bijwerken
  91. Vereisten controleren (PowerShell-modules)
  92. Versie-informatie

   0. Afsluiten (vraagt of de app weg moet)

Keuze:
```

**Gedrag**

- Na elke optie keert het menu terug; filters (periode, user) worden gevraagd met een standaardwaarde, bijv. 7 dagen.
- Alles loopt via het menu; je hoeft geen losse cmdlets te kennen. Nieuwe opties zijn een bestand in `Options/` en verschijnen vanzelf in het menu.
- Optie 1 en 4 vragen om een delegated login als klantadmin (optie 2 alleen als verlengen zonder login niet lukt); alle andere opties gebruiken de app. Zonder app staan ze grijs met de melding “eerst optie 1”.
- Nummering per groep (1–9 toegang, 10–19 uitlezen, 20+ acties) laat ruimte voor uitbreiding zonder hernummeren.

**Acties: selecteren en bevestigen**

1. De module toont de kandidaten genummerd, bijv. alle CA-policies met state `disabled`, met naam, laatst gewijzigd en ID.
2. Je kiest nummers (`2,5` of `1-3`); `alle` vraagt een extra bevestiging.
3. De module toont wat er weggaat en vraagt `ja` om door te gaan.
4. Vóór verwijderen wordt elke policy als JSON lokaal opgeslagen, zodat hij terug te zetten is.
5. Report-only policies tellen niet als uitgeschakeld en worden niet als kandidaat getoond.

## Architectuur en check-framework

Elke check is een los bestand met metadata; de kern verbindt, laadt de checks voor de gekozen tier, draait ze en bundelt de uitkomst in één resultaatmodel.

```mermaid
flowchart LR
  A[Start-AlignmentMenu<br/>keuze met cijfers] --> B[Connect + preflight<br/>app-only met certificaat]
  B --> C[Optie-loader<br/>Checks/ en Actions/]
  C --> D[Checks en acties<br/>Graph + Exchange Online]
  D --> E[Resultaatmodel<br/>status, objecten, remediatie]
  E --> F[Output<br/>PowerShell-console]
```

Het verdict per baseline-onderdeel is de zwaarste status van de checks die eraan gekoppeld zijn.

**Repository-structuur**

```text
alignmentprereq/
  install.sh
  AlignmentReadiness/
    AlignmentReadiness.psd1 / .psm1
    Public/     Start-AlignmentMenu, Invoke-AlignmentReadiness, Connect-AlignmentTenant, Update-AlignmentReadiness,
                New-AlignmentApp, Update-AlignmentAppCertificate, Get-AlignmentApp, Remove-AlignmentApp
    Private/    Invoke-GraphPaged, Test-Prerequisites, New-CheckResult, Get-LocalConfig
    Checks/     CA-001.AdminsWithLicenses.ps1, EXO-001.AntiSpamAllowLists.ps1, ...
    Actions/    CA-ACT-01.RemoveDisabledCAPolicies.ps1
    Reporters/  Html.ps1, Json.ps1
    Mappings/   InforcerBaseline.json
  Tests/
  docs/       PRD.md
  .github/workflows/
```

**Checkdefinitie**

```powershell
@{
    Id              = 'CA-001'
    Version         = '1.0.0'
    Title           = 'Admins met licenties'
    BaselinePolicy  = @('CA - Sign-in frequency admins')
    Tier            = 'Tier0'
    Workload        = 'EntraID'
    RequiredScopes  = @('RoleManagement.Read.Directory', 'Directory.Read.All')
    RequiredLicense = $null
    Test            = {
        param($Context)
        # Get-calls via $Context, retourneert New-CheckResult
    }
}
```

**Resultaatmodel**

- `CheckId`, `CheckVersion`, `TenantId`, `RunId`, `Timestamp`
- `Status`: Ready, ActionRequired, Blocking, NotApplicable, NotRun
- `Summary`: één zin, bijv. “3 van 7 admins hebben een licentie met mailbox”
- `AffectedObjects`: lijst met id, UPN/naam en reden
- `Remediation`: concrete actie, eventueel met link of commando
- `Evidence`: aantallen, periode en gebruikte bron (sign-in logs of configuratie)
- `Error` en `DurationMs`

## Initiële check-catalogus

De eerste set dekt Conditional Access, MFA, Entra-logs en Exchange anti-spam; elke regel is een menuoptie of onderdeel daarvan.

| ID | Check of actie | Waarom | Bron | Signaal |
| --- | --- | --- | --- | --- |
| CA-001 | Admins met licenties | Sign-in frequency voor admins | Graph: roleAssignments + assignedLicenses | Lid van een privileged rol met licentie voor mailbox/Teams |
| CA-002 | Legacy authenticatie in gebruik | Block legacy authentication | Graph: signIns (clientAppUsed) | Succesvolle legacy sign-ins in de periode |
| CA-003 | SMTP AUTH ingeschakeld | Block legacy authentication | EXO: Get-TransportConfig, Get-CASMailbox | SMTP AUTH aan op org- of mailboxniveau |
| CA-004 | Break-glass accounts | Exclusions in alle CA-policies | Graph: users + CA-policies | Geen break-glass of niet uitgesloten |
| CA-005 | Overzicht CA-policies en security defaults | Startpunt alignment | Graph: conditionalAccessPolicies, security defaults | Security defaults aan; per policy state aan / uit / report-only |
| CA-ACT-01 | Uitgeschakelde CA-policies verwijderen | Opschonen vóór alignment | Graph: conditionalAccessPolicies (DELETE) | Alleen geselecteerde policies met state disabled |
| MFA-001 | Alleen voice/SMS als MFA | Authentication strength | Graph: userRegistrationDetails | Geen sterkere methode geregistreerd |
| MFA-002 | Users zonder MFA-registratie | Require MFA for all users | Graph: userRegistrationDetails | Actieve, gelicentieerde users zonder methode |
| LOG-001 | Sign-in logs | Analyse vóór CA-wijziging | Graph: auditLogs/signIns | Filter op user, app, periode, client app |
| LOG-002 | Audit logs | Wie wijzigde wat | Graph: auditLogs/directoryAudits | Filter op activiteit en periode |
| EXO-001 | Anti-spam allow lists | Gewhiteliste domeinen en adressen omzeilen filtering | EXO: Get-HostedContentFilterPolicy (AllowedSenderDomains, AllowedSenders) en bijbehorende rules | Elke policy met allowed domains of adressen, plus op wie de policy van toepassing is |
| EXO-002 | Whitelisting buiten anti-spam | Zelfde effect via andere route | EXO: Get-TenantAllowBlockListItems, Get-TransportRule (SetSCL -1) | Allow-entries en mailflowregels die spamfilter overslaan |
| EXO-003 | Automatische forwarding via outbound policy | Datalekrisico | EXO: Get-HostedOutboundSpamFilterPolicy (AutoForwardingMode), Get-HostedOutboundSpamFilterRule | Policies met forwarding `On` en de afzenders/domeinen waarvoor ze gelden |
| EXO-004 | Mailboxen die daadwerkelijk forwarden | Koppelt policy aan praktijk | EXO: Get-Mailbox (ForwardingSmtpAddress, ForwardingAddress) | Mailboxen met forwarding, intern of extern |
| LIC-001 | Entra ID P1/P2 aanwezig | Bepaalt wat mogelijk is | Graph: subscribedSkus | Geen P1: CA en sign-in logs via Graph niet mogelijk |
| EXO-005 | Shared mailboxen met actief account | Een shared mailbox hoort niet zelf in te loggen; een ingeschakeld account met wachtwoord is een aanvalsingang | EXO: Get-EXOMailbox -RecipientTypeDetails SharedMailbox; Graph: users (accountEnabled, signInActivity, assignedLicenses) | Account enabled en laatste aanmelding ouder dan 30 dagen (instelbaar) of nooit; per mailbox ook laatste niet-interactieve aanmelding en licentie. signInActivity vereist Entra ID P1 |

Statussen per check: **Klaar**, **Actie nodig** (kan aan na kleine fix), **Blokkerend** (niet aanzetten), **Niet van toepassing**, **Niet uitgevoerd** (rechten of licentie ontbreken).

## Rapportage en output

In v1 komt alle uitvoer als tabel in de PowerShell-console; bestanden volgen later.

- **Console**: `Format-Table` met de belangrijkste kolommen, gesorteerd op relevantie; bij veel rijen de eerste 50 plus een telling.
- **Objecten**: elke functie geeft PowerShell-objecten terug, zodat `| Export-Csv` of `| Out-GridView` (Windows) direct werkt.
- **Later**: HTML-rapport en JSON per tenant op basis van hetzelfde resultaatmodel.

Persoonsgegevens (UPN’s) blijven in de sessie; de module schrijft niets weg behalve de JSON-back-up van verwijderde CA-policies.

## Non-functionele eisen

| Eis | Invulling |
| --- | --- |
| Uitlezen read-only | Opties 10–19 gebruiken alleen Get-/List-calls; een Pester-test faalt als zo’n functie een Set-/New-/Remove-cmdlet of POST/PATCH/DELETE bevat |
| Schrijfacties gecontroleerd | Alleen app-beheer en opties 20+ schrijven; altijd selectie, bevestiging, `-WhatIf`-ondersteuning en back-up vóór verwijderen |
| Minimale rechten | Schrijfrecht op CA (`Policy.ReadWrite.ConditionalAccess`) alleen met `-EnableActions` |
| Platform | PowerShell 7.4+ op macOS en Linux (install.sh); Windows werkt met handmatige installatie |
| Performance | Een menuoptie geeft binnen 30 seconden resultaat bij \~1.000 users; Graph-paging en server-side filters |
| Throttling | Retry met backoff op 429/503 via één gedeelde helper |
| Foutafhandeling | Een falende optie geeft een melding en keert terug naar het menu |
| Secrets | Geen client secrets; certificaatsleutel alleen lokaal; geen tokens op schijf |
| Logging | Transcript per sessie met tenant, app-ID en uitgevoerde opties en acties |
| Kwaliteit | PSScriptAnalyzer schoon; Pester-tests met gemockte API-responses |
| Versiebeheer | Semver, releases via tags in GitHub |

## Fasering en milestones

Fase 1 t/m 3 vormen het eerste raamwerk; daarna groeit het menu per optie.

1. **Repo en installatie**: repo-structuur, manifest, `install.sh`, `Update-AlignmentReadiness`, GitHub Actions en eerste release `v0.1.0`.
2. **App-beheer en menu**: `Start-AlignmentMenu` met opties 1–4, `New-`/`Get-`/`Remove-AlignmentApp` en `Connect-AlignmentTenant`; testen op een eigen testtenant inclusief volledig opruimen.
3. **Certificaatbeheer**: `Update-AlignmentAppCertificate`, opruimen bij afsluiten en waarschuwing bij bijna verlopen certificaat; testen dat de app na verloop niet meer werkt.
4. **Eerste uitleesopties**: 12 (CA-policies), 15 (anti-spam allow lists), 16 (outbound forwarding) en 17 (shared mailboxen).
5. **Eerste actie**: 20 (uitgeschakelde CA-policies verwijderen) met selectie, bevestiging en back-up.
6. **Uitbreiden**: logs (10, 11), MFA (13), admins met licenties (14), daarna HTML/JSON-rapportage.

## Risico’s en open vragen

**Risico’s**

- De app krijgt met `-EnableActions` schrijfrecht op Conditional Access. Wie de privesleutel steelt, kan binnen de geldigheid de tenant openzetten; daarom 24 uur geldigheid, een goed beschermde sleutel en direct verwijderen na gebruik.
- Een app blijft achter als `Remove-AlignmentApp` niet draait. `Get-AlignmentApp`, het herkenningsmerk en een korte certificaatgeldigheid beperken de schade.
- Consent en de Exchange-roltoewijzing kunnen enkele minuten nodig hebben voordat ze werken.
- Klanten zonder Entra ID P1 leveren geen sign-in logs via Graph; de retentie van 30 dagen kan zelden gebruikte clients missen.
- Verwijderde CA-policies zijn alleen terug te zetten via de lokale JSON-back-up.

**Open vragen**

- [ ] Welke GDAP-rollen hebben engineers standaard per klant?
- [ ] Kan Inforcer de baseline-policynamen/ID’s via API leveren voor de mapping?
- [ ] Welke drempels gelden, bijv. 0 legacy sign-ins of uitzonderingen voor bekende devices?
- [ ] Is naast `install.sh` ook een installatiescript voor Windows nodig?

## Backlog en toekomstige ideeën

- Intune: percentage compliant/managed devices per platform, vóór een “require compliant device”-policy.
- Report-only impact: bestaande report-only CA-policies uitlezen en de verwachte impact uit sign-in logs halen.
- Named locations en sign-ins uit landen buiten de geo-blokkade.
- Phishing-resistente methoden (FIDO2/passkeys) per admin, vóór een strengere authentication strength voor admins.
- PIM: permanente vs eligible roltoewijzingen.
- Guests: aantal guests met recente sign-ins, vóór guest-CA-policies.
- Exchange: forwarding naar externe adressen, mailbox-auditing, DKIM/DMARC-status.
- Actie bij EXO-005: aanmelden blokkeren (accountEnabled = false) voor geselecteerde shared mailboxen, met selectie en bevestiging zoals optie 20.
