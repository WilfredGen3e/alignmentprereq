# alignmentprereq

PowerShell-module **AlignmentReadiness**: laat per Microsoft 365-tenant zien wat je veilig kunt inschakelen vóór alignment met de baseline, en ruimt gericht op. Alles loopt via één interactief menu.

## Installeren

Vereist: [PowerShell 7.4+](https://aka.ms/powershell) (`pwsh`, niet Windows PowerShell 5.1).

### Windows

Open **PowerShell 7** en voer uit:

```powershell
irm https://raw.githubusercontent.com/WilfredGen3e/alignmentprereq/main/install.ps1 | iex
```

Nog geen PowerShell 7? `winget install --id Microsoft.PowerShell --source winget`

Specifieke versie of branch:

```powershell
& ([scriptblock]::Create((irm https://raw.githubusercontent.com/WilfredGen3e/alignmentprereq/main/install.ps1))) -Version 0.1.0
& ([scriptblock]::Create((irm https://raw.githubusercontent.com/WilfredGen3e/alignmentprereq/main/install.ps1))) -Branch main
```

### macOS / Linux

```sh
curl -fsSL https://raw.githubusercontent.com/WilfredGen3e/alignmentprereq/main/install.sh | sh
```

Specifieke versie of direct vanaf een branch:

```sh
curl -fsSL https://raw.githubusercontent.com/WilfredGen3e/alignmentprereq/main/install.sh | sh -s -- --version 0.1.0
curl -fsSL https://raw.githubusercontent.com/WilfredGen3e/alignmentprereq/main/install.sh | sh -s -- --branch main
```

Beide scripts installeren ook de benodigde modules (`Microsoft.Graph.Authentication`, `ExchangeOnlineManagement`).

## Gebruik

```powershell
alignment
```

Dat is het enige commando dat je hoeft te onthouden. Bij het starten controleert het menu of de benodigde modules aanwezig zijn (en biedt aan ze te installeren) en of er een nieuwere versie is (hooguit een keer per uur). Daarna kies je met cijfers wat je wilt zien of doen.

| Nummers | Groep |
| --- | --- |
| 1–9 | Toegang (app-registratie, rechten, certificaat) |
| 10–19, 30–49 | Uitlezen |
| 20–29 | Acties (altijd met selectie en bevestiging) |
| 90–99 | Module (bijwerken, vereisten, versie) |

## Bijwerken

Via het menu (optie 90) of:

```powershell
Update-AlignmentReadiness
```

## Ontwikkelen

- Nieuwe menuoptie: een bestand in `AlignmentReadiness/Options/` dat `Register-AlignmentMenuOption` aanroept.
- Tests: `Invoke-Pester ./Tests`
- Release: verhoog `ModuleVersion` in het manifest en merge naar `main`. GitHub Actions draait dan eerst lint en tests, en maakt daarna zelf tag `vX.Y.Z` en de release met pakketten.

Zie [docs/PRD.md](docs/PRD.md) voor de volledige productbeschrijving.
