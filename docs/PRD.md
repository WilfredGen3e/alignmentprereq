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

1. Per klanttenant een readiness-rapport per baseline-onderdeel: Klaar / Actie nodig / Blokkerend / Niet van toepassing.
2. Elke bevinding noemt de getroffen objecten (users, mailboxen, apps) en een concrete remediatie.
3. Checks zijn gekoppeld aan de Inforcer-baselinepolicy waar ze bij horen.
4. Nieuwe checks toevoegen is één bestand plus metadata, zonder de kern aan te passen.
5. Toegang per tenant via een tijdelijke app-registratie die de module zelf aanmaakt, met een IP-gebonden CA-policy afschermt en na afloop weer verwijdert.
6. Installeren met één sh-script en updaten vanuit de GitHub-repository met één commando.

**Non-goals**

- Checks wijzigen niets in de klanttenant. Alleen de app-beheerfuncties schrijven, en die ruimen hun eigen objecten weer op.
- Geen vervanging van Inforcer: de module adviseert, Inforcer alignt.
- Geen dashboard of dataopslag; output is een rapportbestand.
- Geen koppelingen met andere tools in v1.
- Geen check op de baseline tenant zelf.

## Gebruikers en use cases

| Gebruiker | Use case | Verwachte output |
| --- | --- | --- |
| Engineer die een tenant alignt | Vóór alignment checken wat veilig kan | Rapport met blokkades en acties |
| Engineer bij onboarding | Nulmeting bij een nieuwe klant | Volledig readiness-overzicht als startpunt |
| Collega die de klant informeert | Uitleggen wat er vóór een securityverbetering moet gebeuren | Leesbare HTML-samenvatting |

**Voorbeeldflow**

1. `New-AlignmentApp -TenantId contoso.onmicrosoft.com -AllowedIp 203.0.113.10` — engineer meldt zich eenmalig delegated aan; app, certificaat en CA-policy worden aangemaakt.
2. `Invoke-AlignmentReadiness -TenantId contoso.onmicrosoft.com -Baseline Tier0` — verbindt app-only met het certificaat en draait de checks.
3. Rapport (HTML + JSON) wordt weggeschreven; samenvatting verschijnt in de console.
4. `Remove-AlignmentApp -TenantId contoso.onmicrosoft.com` — verwijdert CA-policy, named location, app en certificaat.

## Authenticatie en toegang

De module maakt per klanttenant een tijdelijke app-registratie aan, draait de checks app-only met een certificaat en verwijdert alles weer na afloop.

**Levenscyclus**

1. Engineer meldt zich delegated aan op de klanttenant met zijn partneraccount (GDAP). Dit is alleen nodig voor aanmaken en verwijderen.
2. `New-AlignmentApp` maakt een single-tenant app met service principal, kent read-only applicatierechten toe, geeft admin consent en uploadt de publieke sleutel van een lokaal gegenereerd certificaat.
3. `Add-AlignmentAppIpRestriction` maakt een named location met het toegestane IP-adres en een CA-policy die de app vanaf elk ander adres blokkeert.
4. Checks draaien app-only via `Connect-AlignmentTenant`.
5. `Remove-AlignmentApp` verwijdert CA-policy, named location, roltoewijzing, app en het lokale certificaat.

**Applicatierechten (read-only)**

- Microsoft Graph: `Policy.Read.All`, `Directory.Read.All`, `AuditLog.Read.All`, `UserAuthenticationMethod.Read.All`, `Reports.Read.All`, `RoleManagement.Read.Directory`.
- Exchange Online: `Exchange.ManageAsApp` plus de Entra-rol Global Reader op de service principal.

**Delegated rollen voor aanmaken en opruimen (te valideren in onze GDAP-relaties)**

- Application Administrator: app en service principal.
- Privileged Role Administrator: admin consent voor applicatierechten en toewijzen van Global Reader.
- Conditional Access Administrator: named location en CA-policy.

**Beperking IP-afscherming**

Conditional Access voor workload identities vereist een Microsoft Entra Workload ID Premium-licentie in de klanttenant. Zonder die licentie kan de CA-policy niet worden aangemaakt. De module controleert dit vooraf en meldt het; de app is dan alleen beschermd door het certificaat, een korte geldigheid en verwijdering direct na de run.

**Licentie-afhankelijkheid checks**

Sign-in logs en het registratierapport via Graph vereisen Entra ID P1 in de klanttenant. Zonder P1 valt een check terug op configuratie (bijv. SMTP AUTH aan/uit) in plaats van daadwerkelijk gebruik, en meldt het rapport dat.

## Eerste raamwerk: installatie, update en app-beheer

Het eerste dat we bouwen is het raamwerk rond de checks: installeren, updaten, app-registratie beheren en verbinden. De checks volgen daarna.

| Functie | Doel | Belangrijkste parameters |
| --- | --- | --- |
| `install.sh` | Module installeren vanuit GitHub | `--version`, `--branch` |
| `Update-AlignmentReadiness` | Nieuwste versie uit de repository installeren | `-Version`, `-Prerelease`, `-KeepOld` |
| `New-AlignmentApp` | App-registratie en certificaat in klanttenant aanmaken | `-TenantId`, `-AllowedIp`, `-CertificateValidityDays` (standaard 7) |
| `Add-AlignmentAppIpRestriction` | Named location en CA-policy die de app beperkt tot één of meer IP-adressen | `-TenantId`, `-AllowedIp` |
| `Get-AlignmentApp` | Status tonen en achtergebleven apps vinden | `-TenantId` |
| `Remove-AlignmentApp` | Alle aangemaakte objecten opruimen | `-TenantId`, `-WhatIf` |
| `Connect-AlignmentTenant` | App-only verbinden met Graph en Exchange Online | `-TenantId` |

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
- Met `-AllowedIp` roept hij direct `Add-AlignmentAppIpRestriction` aan.
- Slaat tenant-ID, app-ID en certificaat-thumbprint lokaal op voor `Connect-AlignmentTenant`.

**Add-AlignmentAppIpRestriction**

- Maakt een named location met de opgegeven IP-adressen (/32) en een herkenbare naam.
- Maakt een CA-policy: workload identity = deze service principal, alle resources, alle locaties behalve de named location, grant = block. Direct ingeschakeld.
- Controleert vooraf op Workload ID Premium en stopt met een duidelijke melding als die ontbreekt.
- Opnieuw aanroepen met een ander IP-adres werkt de named location bij.

**Remove-AlignmentApp**

- Volgorde: CA-policy, named location, roltoewijzing, service principal, app (ook permanent uit verwijderde items), lokaal certificaat en config.
- Verwijdert alleen objecten met het herkenningsmerk; ondersteunt `-WhatIf` en `-Confirm`.
- Meldt wat wel en niet verwijderd is, bijvoorbeeld bij ontbrekende rechten.

**Repository**

- Publieke repository [WilfredGen3e/alignmentprereq](https://github.com/WilfredGen3e/alignmentprereq) met branch `main` en releases per tag; code, docs en deze PRD staan daar.
- GitHub Actions: PSScriptAnalyzer, Pester, controle dat manifestversie en tag gelijk zijn, release-zip bouwen.
- Geen tenant-ID’s, certificaten of rapporten in de repo (`.gitignore`).

## Architectuur en check-framework

Elke check is een los bestand met metadata; de kern verbindt, laadt de checks voor de gekozen tier, draait ze en bundelt de uitkomst in één resultaatmodel.

```mermaid
flowchart LR
  A[Invoke-AlignmentReadiness<br/>-TenantId, -Baseline Tier0] --> B[Connect + preflight<br/>app-only met certificaat]
  B --> C[Check-loader<br/>Checks/*.ps1 met metadata]
  C --> D[Checks read-only<br/>Graph + Exchange Online]
  D --> E[Resultaatmodel<br/>status, objecten, remediatie]
  E --> F[Reporters<br/>HTML-rapport en JSON]
```

Het verdict per baseline-onderdeel is de zwaarste status van de checks die eraan gekoppeld zijn.

**Repository-structuur**

```text
alignmentprereq/
  install.sh
  AlignmentReadiness/
    AlignmentReadiness.psd1 / .psm1
    Public/     Invoke-AlignmentReadiness, Connect-AlignmentTenant, Update-AlignmentReadiness,
                New-AlignmentApp, Add-AlignmentAppIpRestriction, Get-AlignmentApp, Remove-AlignmentApp
    Private/    Invoke-GraphPaged, Test-Prerequisites, New-CheckResult, Get-LocalConfig
    Checks/     CA-001.AdminsWithLicenses.ps1, CA-002.LegacyAuthUsage.ps1, ...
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

De eerste set richt zich op Conditional Access en MFA uit Tier 0; de catalogus groeit per baseline-onderdeel.

| ID | Check | Raakt baseline-onderdeel | Bron | Blokkerend als |
| --- | --- | --- | --- | --- |
| CA-001 | Admins met licenties | Sign-in frequency / periodieke herauthenticatie voor admins | Graph: roleAssignments + assignedLicenses | Een lid van een privileged rol heeft een licentie met mailbox/Teams |
| CA-002 | Legacy authenticatie in gebruik | Block legacy authentication | Graph: signIns (clientAppUsed, 30 dagen) | Succesvolle legacy sign-ins in de periode |
| CA-003 | SMTP AUTH ingeschakeld | Block legacy authentication | EXO: Get-TransportConfig, Get-CASMailbox | Org- of mailboxniveau SMTP AUTH aan, met gebruik |
| MFA-001 | Alleen voice/SMS als MFA | Authentication strength / Authenticator verplicht | Graph: userRegistrationDetails | User heeft geen sterkere methode geregistreerd |
| MFA-002 | Users zonder MFA-registratie | Require MFA for all users | Graph: userRegistrationDetails | Actieve, gelicentieerde users zonder methode |
| CA-004 | Break-glass accounts | Alle CA-policies (exclusions) | Graph: users + CA-policies | Geen break-glass gevonden of niet uitgesloten |
| CA-005 | Bestaande CA-policies en security defaults | Alle CA-policies | Graph: conditionalAccessPolicies, identitySecurityDefaultsEnforcementPolicy | Security defaults aan (conflicteert met CA) |
| CA-006 | Service-/gedeelde accounts die interactief inloggen | Require MFA for all users | Graph: signIns, users | Accounts zonder MFA met regelmatige sign-ins |
| LIC-001 | Entra ID P1/P2 aanwezig | Alle CA-policies | Graph: subscribedSkus | Geen P1: CA niet mogelijk |

Statussen per check: **Klaar**, **Actie nodig** (kan aan na kleine fix), **Blokkerend** (niet aanzetten), **Niet van toepassing**, **Niet uitgevoerd** (rechten of licentie ontbreken).

## Rapportage en output

Elke run levert een HTML-rapport voor mensen en JSON met dezelfde data voor verdere verwerking.

- **HTML-rapport**: kop met tenant, datum, baseline-tier en gebruikte rechten; per baseline-onderdeel een verdict (“Kan aan” / “Eerst actie” / “Niet aanzetten”) met de onderliggende checks, getroffen objecten (inklapbaar) en remediatie.
- **JSON**: volledige resultaten volgens het resultaatmodel, versie van module en checks, inclusief ruwe aantallen.
- **Console**: tabel met CheckId, status en aantal getroffen objecten.

Persoonsgegevens (UPN’s) staan alleen in de getroffen-objecten-lijst; met `-Anonymize` worden ze vervangen door aantallen.

## Non-functionele eisen

| Eis | Invulling |
| --- | --- |
| Checks read-only | Checks gebruiken alleen Get-/List-calls; een Pester-test faalt als een check een Set-/New-/Remove-cmdlet of POST/PATCH/DELETE bevat |
| Schrijfacties beperkt | Alleen de app-beheerfuncties schrijven in de klanttenant, ondersteunen `-WhatIf` en raken alleen objecten met het herkenningsmerk |
| Platform | PowerShell 7.4+ op macOS en Linux (install.sh); Windows werkt met handmatige installatie |
| Performance | Eén tenant in onder de 5 minuten bij \~1.000 users; Graph-paging, server-side filters op sign-in logs |
| Throttling | Retry met backoff op 429/503 via één gedeelde helper |
| Foutafhandeling | Een falende check stopt de run niet; status “Niet uitgevoerd” met foutmelding |
| Secrets | Geen client secrets; certificaatsleutel alleen lokaal; geen tokens op schijf |
| Logging | Transcript per run met tenant, app-ID, scopes en duur per check |
| Kwaliteit | PSScriptAnalyzer schoon; Pester-tests met gemockte API-responses |
| Versiebeheer | Semver, releases via tags in GitHub; checks hebben een eigen versie |

## Fasering en milestones

Fase 1 t/m 3 vormen het eerste raamwerk; de checks bouwen daarop voort.

1. **Repo en installatie**: repo-structuur, manifest, `install.sh`, `Update-AlignmentReadiness`, GitHub Actions en eerste release `v0.1.0`.
2. **App-beheer**: `New-AlignmentApp`, `Get-AlignmentApp`, `Remove-AlignmentApp` en `Connect-AlignmentTenant`; testen op een eigen testtenant inclusief volledig opruimen.
3. **IP-afscherming**: `Add-AlignmentAppIpRestriction` met licentiecheck op Workload ID Premium; testen dat de app vanaf een ander IP-adres wordt geblokkeerd.
4. **Check-framework**: check-loader, resultaatmodel, JSON-output en `Invoke-AlignmentReadiness`.
5. **Eerste drie checks**: CA-001 (admins met licenties), CA-002 (legacy auth) en MFA-001 (alleen voice/SMS) met Pester-tests.
6. **Rapportage en uitbreiding**: HTML-rapport, overige checks uit de catalogus, koppeling op Inforcer-policynamen.

## Risico’s en open vragen

**Risico’s**

- Veel klanten hebben geen Workload ID Premium; dan is de IP-gebonden CA-policy niet mogelijk.
- Onze GDAP-relaties bevatten mogelijk niet de rollen voor aanmaken en opruimen (Privileged Role Administrator, Conditional Access Administrator).
- Een app blijft achter als `Remove-AlignmentApp` niet draait. `Get-AlignmentApp`, het herkenningsmerk en een korte certificaatgeldigheid beperken de schade.
- Consent en de Exchange-roltoewijzing kunnen enkele minuten nodig hebben voordat ze werken.
- Klanten zonder Entra ID P1 leveren geen sign-in logs; legacy-auth-checks zijn daar minder betrouwbaar. De retentie van 30 dagen kan zelden gebruikte clients missen.
- Rapporten bevatten persoonsgegevens; ze horen niet in de repository.

**Open vragen**

- [ ] Is IP-afscherming verplicht? Zo ja: draaien we niet bij klanten zonder Workload ID Premium, of wel met kortere certificaatgeldigheid?
- [ ] Welk vast IP-adres (of welke adressen) staan we toe?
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
