# PRD – Alignment Readiness Checks (PowerShell-module)

18-12-2026, bijgewerkt 29-12-2026

## Context en probleemstelling

We bouwen een PowerShell-module die per klanttenant vaststelt welke baseline-instellingen veilig ingeschakeld kunnen worden, vóórdat we via Inforcer alignen.

Onze baseline tenant is de bron waarvan Inforcer de policies (Tier 0, later Tier 1 en 2) naar klanttenants alignt. Inforcer vergelijkt configuratie, maar weet niet of een klant er klaar voor is. Een Conditional Access-policy die technisch correct is, kan bij een klant gebruikers buitensluiten of processen breken.

Voorbeelden uit de praktijk:

- Admin-accounts met licenties (mailbox, Teams) blokkeren het inschakelen van periodieke herauthenticatie / sign-in frequency voor admins.
- Legacy authenticatie is nog in gebruik (SMTP AUTH door printers/scanners, oude Outlook-clients, IMAP/POP).
- Gebruikers hebben alleen voice (of SMS) als MFA-methode geregistreerd, waardoor een strengere authentication strength ze buitensluit.

Nu worden dit soort zaken handmatig of na een incident ontdekt. De module maakt ze vooraf zichtbaar met een rapport per tenant: wat kan direct aan en wat moet eerst opgelost worden.

## Positionering ten opzichte van Maester

Vergeleken op 29-12-2026 met de broncode van Maester. Maester toetst of een instelling goed staat. Deze module laat zien wie of wat er last van heeft als je een instelling aanzet, en ruimt dat gericht op.

- **Overlap:** anti-phishing (ORCA.228/229), allow lists (ORCA.109/118, MT.1043) en admins met licentie (CIS 1.1.1/1.1.4) zitten grotendeels ook in Maester. Onze checks blijven, omdat ze de betrokken accounts en het gebruik tonen.
- **Niet gevonden in Maester:** registratiecampagne, inactieve gasten, gebruik van legacy authenticatie, gebruikers met alleen voice/SMS, geen recente MFA-aanmelding en alle opschoonacties.
- **Uitgangspunt:** geen algemene instellingenchecks nabouwen; daarvoor kan Maester als brede nulmeting naast de module draaien. Er komt geen koppeling.
- **Business Premium:** de app-checks MT.1077 t/m MT.1079 van Maester vragen Defender XDR met app governance en Defender for Identity. Onze app-check gebruikt alleen Graph en Entra ID P1.

## Doelen en non-goals

**Doelen**

1. Een interactief menu in PowerShell waarin je met cijfers kiest welke data je opvraagt of welke actie je uitvoert; resultaat verschijnt direct in de console.
2. Per klanttenant inzicht in wat veilig aan kan: CA-readiness, MFA-registratie, legacy auth, Entra sign-in- en auditlogs, Exchange anti-spam- en forwardinginstellingen.
3. Gerichte opschoonacties (eerst: uitgeschakelde CA-policies verwijderen) waarbij je zelf selecteert wat weg mag, nooit alles tegelijk.
4. Toegang via een app-registratie die de module na één keer aanmelden als klantadmin zelf aanmaakt, beveiligt met een certificaat dat 24 uur geldig is (te verlengen) en weer verwijdert.
5. Nieuwe checks en acties toevoegen is één bestand plus metadata; ze verschijnen automatisch in het menu.
6. Apps met te hoge rechten vinden, met de stappen om ze veilig te beperken of op te ruimen.
7. Installeren met één script (install.ps1 voor Windows, install.sh voor macOS/Linux) en updaten vanuit de GitHub-repository met één commando of menuoptie 90.

**Non-goals**

- Geen automatische wijzigingen: elke schrijfactie vraagt om selectie en bevestiging.
- Geen vervanging van Inforcer: de module adviseert en ruimt gericht op, Inforcer alignt.
- Geen dashboard of dataopslag in v1; output is de console (HTML en JSON later).
- Geen koppelingen met andere tools in v1.
- Geen algemene toets van instellingen tegen best practices; dat doen Maester en Inforcer. Uitzondering: optie 26, omdat het groeps-ID per tenant verschilt en dus niet uit een baseline komt.
- Geen check op de baseline tenant zelf.

## Gebruikers en use cases

Op dit moment is er één gebruiker: de beheerder van deze repository. De use cases hieronder beschrijven de situaties waarin de module gebruikt wordt.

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
- Schrijven (Graph): `Policy.ReadWrite.ConditionalAccess` (optie 20) `User.EnableDisableAccount.All` met `User.Read.All` (opties 21 en 22) en `User.DeleteRestore.All` (optie 22). Alleen toekennen als de engineer bij aanmaken (optie 1) of bijwerken (optie 6) kiest voor de actiemodus (`-EnableActions`).
- Exchange Online: `Exchange.ManageAsApp` plus de Entra-rol Global Reader op de service principal.

**Rechten van de klantadmin bij aanmaken**

Global Administrator volstaat. Minimaal nodig: Application Administrator (app) en Privileged Role Administrator (admin consent en roltoewijzing).

**Beveiliging van de app**

Er komt geen IP-gebonden CA-policy, omdat CA voor workload identities een Workload ID Premium-licentie vereist. De app is beveiligd doordat hij kort bestaat en weinig mag:

- Certificaat standaard 24 uur geldig; daarna werkt de app niet meer.
- Verlengen gaat waar mogelijk zonder klantadmin; anders met een extra klantadmin-login.
- Bij afsluiten vraagt het menu of de app verwijderd moet worden (standaard ja).
- Schrijfrechten (CA, accounts in- of uitschakelen en verwijderen) alleen met `-EnableActions`.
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
| `Update-AlignmentAppPermission` | Ontbrekende rechten toevoegen aan een bestaande app (na een module-update of om acties aan te zetten); app en certificaat blijven gelijk | `-Config`, `-EnableActions` |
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

**install.ps1 (Windows)**

- Draait in PowerShell 7.4+; in Windows PowerShell 5.1 meldt het script hoe je PowerShell 7 installeert (`winget install --id Microsoft.PowerShell`).
- Installeert in de module-map van de gebruiker, deblokkeert de bestanden en installeert de afhankelijke modules.
- Aanroep: `irm https://raw.githubusercontent.com/WilfredGen3e/alignmentprereq/main/install.ps1 | iex`; met `-Branch` of `-Version` via `& ([scriptblock]::Create((irm ...))) -Branch main`.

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
- GitHub Actions: PSScriptAnalyzer, Pester, installatietest op Windows en Linux. Een nieuwe ModuleVersion in main levert automatisch tag en release (zip en tar.gz) op, maar pas nadat lint en tests op main geslaagd zijn.
- Geen tenant-ID’s, certificaten of rapporten in de repo (`.gitignore`).

## Interactief menu

`Start-AlignmentMenu` toont een genummerd menu; je kiest met een cijfer en krijgt het resultaat direct als tabel in de console.

```text
AlignmentReadiness 0.8.0 - contoso.nl (verbonden, certificaat geldig tot 19-12 13:00)

 Toegang
    1. App-registratie aanmaken (eenmalig aanmelden als klantadmin)
    2. Certificaat verlengen (nog 24 uur)
    3. Status app en verbinding
    4. App-registratie verwijderen (aanmelden als klantadmin)
    5. Verbinden met een opgeslagen tenant
    6. Rechten van bestaande app bijwerken (aanmelden als klantadmin)

 Uitlezen
   10. MFA: registratiecampagne (status en wie is uitgesloten)
   11. Anti-phishing: uitgesloten domeinen/afzenders en afwijkende policies
   12. Conditional Access-policies (aan / uit / report-only)
   13. MFA: wie gebruikt voice call/SMS, kan het veilig uit?
   14. Admins met een licentie
   15. Anti-spam: toegestane domeinen en adressen
   16. Outbound spam: automatisch doorsturen
   17. Shared mailboxen: account aan en niet/lang niet aangemeld
   18. Legacy authenticatie: gebruik (sign-in logs) en SMTP AUTH
   19. Gastaccounts: lang niet of nooit aangemeld
   30. Licenties: Entra ID P1/P2, Defender, Intune, Exchange
   31. Break-glass accounts: aanwezig en overal uitgesloten?
   32. Gebruikers zonder MFA-registratie
   33. MFA: wie heeft zich lang niet interactief met MFA aangemeld?
   34. Apps met hoge rechten: owners, credentials en laatste gebruik
   36. Apps met client secrets: kun je nieuwe secrets blokkeren?

 Acties
   20. Uitgeschakelde CA-policies verwijderen (zelf kiezen, met back-up)
   21. Shared mailboxen: accounts uitschakelen waarop nooit is aangemeld (kiezen of alles)
   22. Gastaccounts opruimen: nooit of lang niet gebruikt (kiezen of alles, verwijderen of uitschakelen)
   26. Teams aanmaken beperken tot een groep (standaard sg-Teams-Creators)

 Module
   90. Module bijwerken
   91. Vereisten controleren (PowerShell-modules)
   92. Versie-informatie

    0. Afsluiten

Keuze:
```

**Gedrag**

- Na elke optie keert het menu terug; filters (periode, user) worden gevraagd met een standaardwaarde, bijv. 7 dagen.
- Alles loopt via het menu; je hoeft geen losse cmdlets te kennen. Nieuwe opties zijn een bestand in `Options/` en verschijnen vanzelf in het menu.
- Optie 1, 4, 6 en 26 vragen om een delegated login als klantadmin (optie 2 alleen als verlengen zonder login niet lukt); alle andere opties gebruiken de app. Zonder app staan ze grijs met de melding “eerst optie 1”.
- Nummering per groep (1–9 toegang, 10–19 uitlezen, 20+ acties) laat ruimte voor uitbreiding zonder hernummeren.

**Acties: selecteren en bevestigen**

1. De module toont de kandidaten genummerd, bijv. alle CA-policies met state `disabled`, met naam, laatst gewijzigd en ID.
2. Je kiest nummers (`2,5` of `1-3`); `alle` vraagt bij verwijderen een extra bevestiging.
3. De module toont wat er weggaat en vraagt `ja` om door te gaan.
4. Vóór verwijderen wordt elke policy als JSON lokaal opgeslagen, zodat hij terug te zetten is.
5. Report-only policies tellen niet als uitgeschakeld en worden niet als kandidaat getoond.

## Architectuur en check-framework

Elke check is een los bestand met metadata; de kern verbindt, laadt de checks voor de gekozen tier, draait ze en bundelt de uitkomst in één resultaatmodel.

```mermaid
flowchart LR
  A[Start-AlignmentMenu<br/>keuze met cijfers] --> B[Connect + preflight<br/>app-only met certificaat]
  B --> C[Optie-loader<br/>Options/]
  C --> D[Checks en acties<br/>Graph + Exchange Online]
  D --> E[Resultaat<br/>tabellen in de console]
  E --> F[Output<br/>PowerShell-console, klembord]
```

Het verdict per baseline-onderdeel is de zwaarste status van de checks die eraan gekoppeld zijn.

**Repository-structuur**

```text
alignmentprereq/
  install.ps1                 Windows-installer
  install.sh                  macOS/Linux-installer
  AlignmentReadiness/
    AlignmentReadiness.psd1 / .psm1
    Public/     Start-AlignmentMenu (alias alignment), Update-AlignmentReadiness
    Private/    Graph, Certificate, AppRegistration, Connection, Menu, Readers, Actions, ...
    Options/    01-Toegang, 10-Uitlezen, 20-Acties, 90-Module (registreren de menuopties)
  Tests/                      Pester-tests met gemockte API-responses
  docs/PRD.md
  .github/workflows/          CI (lint, tests, installatie) en automatische release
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

Stand bij v0.8.0; de kolom Status laat per check zien of hij gebouwd en bij een klanttenant getest is.

| ID | Check of actie | Menu | Status |
| --- | --- | --- | --- |
| CA-001 | Admins met licentie (rollen met LAPS in de naam tellen niet mee), bron (cloud of lokale AD), laatste aanmeldingen | 14 | Getest |
| CA-002/003 | Legacy authenticatie: geslaagde aanmeldingen (interactief en niet-interactief) en SMTP AUTH | 18 | Getest |
| CA-004 | Break-glass accounts aanwezig en uitgesloten in CA | 31 | Gebouwd, niet getest |
| CA-005 | CA-policies en security defaults, zonder Microsoft-managed policies | 12 | Getest |
| CA-ACT-01 | Uitgeschakelde CA-policies verwijderen (selectie, bevestiging, back-up) | 20 | Getest |
| EXO-ACT-01 | Accounts van shared mailboxen uitschakelen waarop nooit is aangemeld (nummers of alles, een bevestiging, vooraf een lijst op schijf) | 21 | Gebouwd, niet getest |
| GST-ACT-01 | Gasten opruimen: uitnodiging > 90 dagen open, nooit aangemeld en > 1 jaar oud, > 1 jaar niet aangemeld, of al uitgeschakeld en > 180 dagen niet gebruikt | 22 | Gebouwd, niet getest |
| MFA-001 | Gebruikers met alleen voice/SMS (Windows Hello telt niet) en status in methodenbeleid | 13 | Getest |
| MFA-002 | Gebruikers zonder MFA-registratie | 32 | Gebouwd, niet getest |
| MFA-003 | Registratiecampagne: status, instellingen en uitgesloten gebruikers | 10 | Getest |
| LOG-001 | Sign-in logs met filters | - | Nog te bouwen |
| LOG-002 | Audit logs | - | Nog te bouwen |
| EXO-001/002 | Anti-spam allow lists, Tenant Allow/Block List, mailflowregels met SCL -1 | 15 | Getest |
| EXO-003/004 | Outbound forwarding en mailboxen die doorsturen (eigen domein of EXTERN) | 16 | Getest |
| EXO-005 | Shared mailboxen met actief account, met kopie naar klembord | 17 | Getest |
| EXO-006 | Anti-phishing: uitgesloten domeinen/afzenders, afwijkingen van standaard, toegestane spoofing | 11 | Getest |
| GST-001 | Gastaccounts 90 dagen of nooit aangemeld, met kopie naar klembord | 19 | Gebouwd, niet getest |
| LIC-001 | Entra ID P1/P2 aanwezig | 30 | Gebouwd, niet getest |
| APP-001 | Apps met een pad naar Global Administrator: rechten, Entra-rollen, owners, credentials, laatste gebruik en advies | 34 | Gebouwd, niet getest |
| APP-002 | Hoog geprivilegieerde apps die vanaf één IP-adres werken | 35 | Nog te bouwen |
| APP-004 | Apps met een geldig client secret, verloopdatum, laatste gebruik en status van de app management policy | 36 | Gebouwd, niet getest |
| APP-ACT-02 | Nieuwe secrets blokkeren voor apps vanaf vandaag, met back-up van de policy | 24 | Nog te bouwen |
| APP-ACT-01 | CA-policy voorstellen die zo'n app tot vaste adressen beperkt | 23 | Nog te bouwen |
| GRP-ACT-01 | Aanmaken van Microsoft 365-groepen en teams beperken tot leden van een groep, of die beperking opheffen | 26 | Gebouwd, niet getest |
| APP-003 | Rapport met stappen, inclusief opruimen van ongebruikte apps | - | Nog te bouwen |

Statussen per check: **Klaar**, **Actie nodig** (kan aan na kleine fix), **Blokkerend** (niet aanzetten), **Niet van toepassing**, **Niet uitgevoerd** (rechten of licentie ontbreken).

## App-check: apps met hoge rechten

Een app met te hoge rechten is een aanvalspad: wie de app, een credential of een owner overneemt, kan Global Administrator worden. De check laat zien of een tenant hiervoor kwetsbaar is en wat er moet gebeuren.

**APP-001 (optie 34, alleen lezen)**

- **Rechten:** applicatierechten en delegated rechten op Microsoft Graph met een direct of indirect pad naar Global Administrator. De indeling volgt Maester MT.1050/MT.1051, aangevuld met drie rechten die Microsoft als kritiek aanmerkt.
- **Entra-rollen op apps:** onder meer Global Administrator, Privileged Role Administrator en Application Administrator, alleen als ze op de hele tenant gelden.
- **Owners:** van de service principal en van de app-registratie. Alleen een owner zonder passende adminrol op de hele tenant is een extra aanvalspad; rollen via een groep en eligible (PIM) tellen mee.
- **Credentials:** aantal geldige secrets en certificaten, alleen voor apps die in de tenant zelf geregistreerd zijn. Daarnaast het aantal geldige credentials op de service principal zelf, ook bij apps van leveranciers; managed identities en SAML-apps vallen daarbuiten.
- **Laatste gebruik:** als app en delegated, uit `servicePrincipalSignInActivities` (beta, Entra ID P1). Standaard is een app na 90 dagen mogelijk ongebruikt. Ontbreken in het rapport is geen bewijs dat een app nooit gebruikt is.
- Een eigen app met alleen applicatierechten en zonder geldig secret, certificaat of federated credential krijgt het advies om op te ruimen.
- De app van deze module zelf wordt herkend en apart benoemd.
- Extra rechten zijn niet nodig; de bestaande leesrechten volstaan volgens de documentatie. Nog bevestigen bij de eerste test.

**APP-002 (optie 35)**

- Leest de aanmeldingen van service principals (beta, Entra ID P1) voor de apps uit APP-001 en telt de IP-adressen.
- Eén vast adres over de hele periode is een kandidaat voor beperking. Toon ook de periode en het aantal aanmeldingen, want weinig aanmeldingen zeggen weinig.

**APP-ACT-01 (optie 23)**

- Stelt per gekozen app een CA-policy voor en maakt die na bevestiging aan in report-only.
- Vereist Workload Identities Premium, dat niet in Business Premium zit, en werkt alleen voor single-tenant apps die in de tenant geregistreerd zijn. In andere gevallen toont de module alleen het advies.

**APP-004 (optie 36, alleen lezen)**

- Toont of nieuwe client secrets geblokkeerd zijn in de standaard app management policy, en vanaf welke datum.
- Toont per app het aantal geldige secrets, wanneer het laatste verloopt, het laatste gebruik en of er nog een nieuw secret bij mag.
- Bestaande secrets blijven na het blokkeren werken tot ze verlopen. Uitzonderingen per app worden alleen geteld, niet verwerkt.

**APP-ACT-02 (optie 24)**

- Volgorde per klant: blokkeren voor nieuwe apps, bestaande apps met een secret overzetten of een uitzondering geven, daarna blokkeren voor alle apps.
- Let op bij koppelingen van leveranciers waarvan de installatie zelf een app met secret aanmaakt; die mislukken na het blokkeren.
- Een PATCH vervangt de hele lijst met restricties, dus eerst de huidige policy lezen, bewaren en aanvullen. Hiervoor is een extra schrijfrecht nodig.

**APP-003 (rapport)**

- Per app de stappen in volgorde: ongebruikte app uitschakelen en later verwijderen, owners weghalen, rechten verlagen, secret vervangen door certificaat, IP-beperking.
- Uitschakelen gaat vóór verwijderen, zodat een vergeten koppeling snel te herstellen is.

## Teams aanmaken beperken (optie 26)

- Standaardnaam van de groep is `sg-Teams-Creators`; een andere naam kan worden ingetypt. Een bestaande groep met die naam wordt gebruikt, anders maakt de module een beveiligingsgroep.
- Toont wie de laatste 30 dagen groepen of teams maakte (audit logs) als kandidaat-leden. Gasten en uitgeschakelde accounts vallen af.
- Geldt voor alle Microsoft 365-groepen, dus ook vanuit Outlook, SharePoint, Planner en Viva Engage. Beheerders houden eigen routes.
- Graph vervangt alle groepsinstellingen in een keer; de module leest ze vlak voor het schrijven opnieuw en stuurt ze volledig mee.
- Een lege groep wordt geweigerd. Eerst groep en leden, daarna pas de beperking.
- Wijzigen gaat met een aparte klantadmin-login (`GroupSettings.ReadWrite.All`, `Group.ReadWrite.All`); de app van de module krijgt geen extra rechten.

## Rapportage en output

In v1 komt alle uitvoer als tabel in de PowerShell-console; bestanden volgen later.

- **Console**: `Format-Table` met de belangrijkste kolommen, gesorteerd op relevantie; bij veel rijen de eerste 50 plus een telling.
- **Objecten**: elke functie geeft PowerShell-objecten terug, zodat `| Export-Csv` of `| Out-GridView` (Windows) direct werkt.
- **Later**: HTML-rapport en JSON per tenant op basis van hetzelfde resultaatmodel.

Persoonsgegevens (UPN’s) blijven in de sessie; de module schrijft niets weg behalve lokaal bij acties: de JSON-back-up van verwijderde CA-policies, de lijsten van uitgeschakelde of verwijderde accounts en de vorige groepsinstellingen (optie 26).

## Non-functionele eisen

| Eis | Invulling |
| --- | --- |
| Uitlezen read-only | Opties 10–19 en 30–49 gebruiken alleen Get-/List-calls; een Pester-test faalt als zo’n functie een Set-/New-/Remove-cmdlet of POST/PATCH/DELETE bevat |
| Schrijfacties gecontroleerd | Alleen app-beheer en opties 20+ schrijven; altijd selectie, bevestiging, `-WhatIf`-ondersteuning en back-up vóór verwijderen |
| Minimale rechten | Schrijfrechten (`Policy.ReadWrite.ConditionalAccess`, `User.EnableDisableAccount.All`, `User.DeleteRestore.All`) alleen met `-EnableActions` |
| Platform | PowerShell 7.4+ op Windows (install.ps1), macOS en Linux (install.sh) |
| Performance | Een menuoptie geeft binnen 30 seconden resultaat bij \~1.000 users; Graph-paging en server-side filters |
| Throttling | Retry met backoff op 429/503 via één gedeelde helper |
| Foutafhandeling | Een falende optie geeft een melding en keert terug naar het menu |
| Secrets | Geen client secrets; certificaatsleutel alleen lokaal; geen tokens op schijf |
| Logging | Transcript per sessie met tenant, app-ID en uitgevoerde opties en acties |
| Kwaliteit | PSScriptAnalyzer schoon; Pester-tests met gemockte API-responses |
| Versiebeheer | Semver; een nieuwe ModuleVersion in main levert automatisch een release op |

## Fasering en milestones

Fase 1 t/m 5 zijn klaar en staan in release v0.2.0; fase 6 is de volgende.

1. **Repo en installatie** (klaar): repo, manifest, `install.sh`, `install.ps1`, `Update-AlignmentReadiness`, GitHub Actions, automatische releases.
2. **App-beheer en menu** (klaar): `Start-AlignmentMenu` met opties 1–5, app aanmaken, status, verwijderen en verbinden.
3. **Certificaatbeheer** (klaar): verlengen, opruimen bij afsluiten en waarschuwing bij bijna verlopen certificaat. Verlengen zonder login via `addKey` werkt nog niet; de route met klantadmin-login wel.
4. **Uitleesopties** (klaar): 10–19.
5. **Eerste actie** (klaar): 20.
6. **Volgende** (gebouwd in v0.3.0, nog testen): licentiecheck (30), break-glass accounts (31) en gebruikers zonder MFA (32).
7. **App-check** (vanaf v0.7.0): APP-001 en APP-004 zijn gebouwd en moeten nog getest worden bij een tenant; daarna APP-002, secrets blokkeren (APP-ACT-02), het rapport (APP-003) en als laatste de CA-policy (APP-ACT-01).
8. **Daarna**: sign-in en audit logs (nieuwe nummers, want 10–19 zijn vol), check-framework met status per check en Inforcer-mapping, PowerShell-objecten als uitvoer voor `Export-Csv`, transcript per sessie, test die afdwingt dat uitleesopties niets wijzigen, controle van rollen vóór optie 1, HTML/JSON-rapport.

## Risico’s en open vragen

**Risico’s**

- De app krijgt met `-EnableActions` schrijfrecht op Conditional Access en mag accounts in- en uitschakelen en verwijderen. Wie de privesleutel steelt, kan binnen de geldigheid de tenant openzetten; daarom 24 uur geldigheid, een goed beschermde sleutel en direct verwijderen na gebruik.
- Een app blijft achter als `Remove-AlignmentApp` niet draait. `Get-AlignmentApp`, het herkenningsmerk en een korte certificaatgeldigheid beperken de schade.
- Consent en de Exchange-roltoewijzing kunnen enkele minuten nodig hebben voordat ze werken.
- Klanten zonder Entra ID P1 leveren geen sign-in logs via Graph; de retentie van 30 dagen kan zelden gebruikte clients missen.
- Verwijderde CA-policies zijn alleen terug te zetten via de lokale JSON-back-up.

**Open vragen**

- [ ] Windows: optie 1 vroeg 2x aanmelden (aanmeldmanager WAM). In v0.2.0 gaat aanmelden via de browser; nog bevestigen dat het nu 1 keer is.
- [ ] 403 direct na het aanmaken van de app: in v0.2.0 wacht de module tot alle rechten in het token staan en haalt bij een 403 zelf een nieuw token op; nog bevestigen.
- [ ] Certificaat verlengen via `addKey` zonder login: uitzoeken of de app daarvoor eigenaar van zichzelf moet zijn (`Application.ReadWrite.OwnedBy`).
- [ ] Nummering: 10–19 (uitlezen) zijn vol. Nieuwe uitleesopties krijgen 30–49, acties blijven 20–29?
- [ ] Kan Inforcer de baseline-policynamen/ID’s via API leveren voor de mapping?
- [ ] App-check: ook rechten op data meenemen (Mail, Files, Sites, Exchange), of alleen paden naar Global Administrator?
- [ ] Welke drempels gelden, bijv. 0 legacy aanmeldingen of uitzonderingen voor bekende devices?

## Backlog en toekomstige ideeën

- Intune: percentage compliant/managed devices per platform, vóór een “require compliant device”-policy.
- Report-only impact: bestaande report-only CA-policies uitlezen en de verwachte impact uit sign-in logs halen.
- Named locations en sign-ins uit landen buiten de geo-blokkade.
- Phishing-resistente methoden (FIDO2/passkeys) per admin, vóór een strengere authentication strength voor admins.
- PIM: permanente vs eligible roltoewijzingen.
- Guests: aantal guests met recente sign-ins, vóór guest-CA-policies.
- Exchange: forwarding naar externe adressen, mailbox-auditing, DKIM/DMARC-status.
