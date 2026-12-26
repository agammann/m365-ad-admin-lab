# Microsoft 365 & Active Directory Administration Lab

[![Identity lab](https://github.com/agammann/m365-ad-admin-lab/actions/workflows/identity.yml/badge.svg?branch=main)](https://github.com/agammann/m365-ad-admin-lab/actions/workflows/identity.yml)

A venue has two Microsoft 365 seats, both in use. Casey starts in the box office, Jules moves to production, and Sam leaves. **Can Casey get a license without interrupting Jules’s access?**

**[Reassign the two licenses](https://project-demos.alx21.chatgpt.site/m365-ad-admin-lab/)** · [Demo source](https://github.com/agammann/m365-ad-admin-lab/blob/main/docs/try-it.html)

PowerShell compares four fictional staff records with an in-memory directory. It stages the new account, updates groups and releases Sam’s seat before assigning it to Casey. A second pass checks that the same roster produces **zero additional changes**.

[Inspect the roster](data/roster.json) · [Read the full result](example.json) · [Try the practice cases](PRACTICE.md)

## Run the lab

Use a **PowerShell 7.2+** terminal with `pwsh` on your path. No tenant, domain controller, administrative rights or PowerShell modules are required. The exercise never sends a directory request.

```powershell
git clone https://github.com/agammann/m365-ad-admin-lab.git
cd m365-ad-admin-lab
```

Without Git, [download the ZIP](https://github.com/agammann/m365-ad-admin-lab/archive/refs/heads/main.zip), extract it and open PowerShell in the folder containing `Invoke-IdentityLab.ps1`.

```powershell
$run = pwsh -NoProfile -File ./Invoke-IdentityLab.ps1 | ConvertFrom-Json
if ($LASTEXITCODE -ne 0) { throw $run.error }
$run.actions.Count
$run.seats | Out-Host
$run.rerunActions.Count
```

Look for **12 actions**, **2 of 2 seats used** and **0 actions on the second pass**. Keep this terminal open to explore `$run`. Starting the script again reloads the original roster.

## Follow the license

The actions contain directory IDs. This command matches each cloud ID to a name in the roster so you can see the order of the handoff.

```powershell
$staff = Get-Content ./data/roster.json -Raw | ConvertFrom-Json
$names = @{}
foreach ($person in $staff.roster) { $names[$person.cloudId] = $person.name }
$run.actions | Where-Object kind -like 'License*' |
    Select-Object kind, @{Name='Employee'; Expression={ $names[$_.user] }}
```

```text
kind          Employee
----          --------
LicenseRemove Sam Cruz
LicenseAdd    Casey Park
```

| Employee | Expected result |
| --- | --- |
| Casey Park | A disabled AD account is staged for activation. Both Box Office memberships and a license are ready. |
| Jules Reed | Production replaces Box Office in AD and in the separate cloud group. Jules keeps the existing seat. |
| Sam Cruz | The AD account is disabled. The two managed Production memberships and the license are removed. Unrelated memberships remain for review. |
| Alex Bell | The usher’s records, badge and memberships stay unchanged. |

The [planner](Invoke-IdentityLab.ps1) makes six AD changes, then checks each staff ID against its expected Entra object ID. Only then does it plan four changes to cloud-managed groups and two license changes. Compare `$run.state` with `$run.rerunState` to see the full records on each pass.

## Test the failure path

Run the [test suite](Test-IdentityLab.ps1) first. It checks the exact 12 actions, their order, the final records and the second pass. Each blocked scenario and malformed roster must return no actions. The final line reports how many cases passed.

```powershell
pwsh -NoProfile -File ./Test-IdentityLab.ps1
```

Now try `NoSeats`. Alex moves to Production, so three people need a license. **Exit 1 is the expected result for this command.**

```powershell
pwsh -NoProfile -File ./Invoke-IdentityLab.ps1 -Scenario NoSeats
$LASTEXITCODE
```

The report should say `No seats available`, with `verified` set to `false`, an empty `actions` array and no proposed state. The original files stay unchanged. The [practice guide](PRACTICE.md) covers duplicate identities, sync failures, invalid locations and inactive accounts.

## Verify the SDK requests (optional)

Install the **.NET 8 SDK** for this step. The first restore downloads the locked packages from NuGet. Run these commands from the repository root.

```powershell
dotnet restore contracts --locked-mode
dotnet build contracts -c Release --no-restore
pwsh -NoProfile -File ./Invoke-IdentityLab.ps1 | dotnet run --project contracts --no-build -c Release
```

Expect `Verified 12 actions` followed by counts by type. The [C# verifier](contracts/Program.cs) builds AD requests and Microsoft Graph SDK requests in memory. It checks directory attributes, HTTP methods, paths and serialized bodies, and requires all eight action types. The PowerShell tests check the intended recipients and sequence.

The [Windows Server and Ubuntu workflow](.github/workflows/identity.yml) also compares the result with [example.json](example.json) and removes one action type to make sure the verifier rejects an incomplete exercise.

## Assumptions and limits

- AD groups and cloud groups have separate owners. The model uses assigned membership and direct licenses for one fictional SKU. It accepts US and CA usage locations.
- The sync checkpoint matches local records. It cannot confirm live synchronization, sign-in, mailbox provisioning or service permissions. Account activation is outside the exercise.
- Failed plans are discarded in memory. A failure across live services would require separate recovery procedures.

### Microsoft references

[Group ownership](https://learn.microsoft.com/en-us/entra/identity/hybrid/how-to-group-source-of-authority-configure) · [Account flags](https://learn.microsoft.com/en-us/troubleshoot/windows-server/active-directory/useraccountcontrol-manipulate-account-properties) · [Usage location](https://learn.microsoft.com/en-us/microsoft-365/enterprise/assign-licenses-to-user-accounts-with-microsoft-365-powershell?view=o365-worldwide) · [Add member](https://learn.microsoft.com/en-us/graph/api/group-post-members?view=graph-rest-1.0) · [Remove member](https://learn.microsoft.com/en-us/graph/api/group-delete-members?view=graph-rest-1.0) · [Assign licenses](https://learn.microsoft.com/en-us/graph/api/user-assignlicense?view=graph-rest-1.0)
