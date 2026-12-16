# Microsoft 365 & Active Directory Administration Lab

[![Identity lab](https://github.com/agammann/m365-ad-admin-lab/actions/workflows/identity.yml/badge.svg)](https://github.com/agammann/m365-ad-admin-lab/actions/workflows/identity.yml)

The box office has a new hire, an employee is moving to production, and a third has left. Both Microsoft 365 licenses are already assigned. Can the venue prepare the correct access before doors open without buying a seat or changing the fourth employee’s account?

This offline lab uses PowerShell to compare a staff roster with fictional Active Directory and Microsoft Entra ID records. A separate C# tool builds and inspects directory and Microsoft Graph request objects in memory. No sign-in, tenant, domain controller or administrator rights are required. No requests are sent.

**[Inspect the starting records](data/roster.json) · [See the complete result](example.json) · [Try the exercises](PRACTICE.md) · [Check the test runs](https://github.com/agammann/m365-ad-admin-lab/actions/workflows/identity.yml)**

## Expected handoff

| Staff member | Change | Expected outcome |
| --- | --- | --- |
| Casey Park | New hire | Stage a disabled AD account for Box Office, prepare both group memberships and allocate the released seat. Activation is outside this exercise. |
| Jules Reed | Transfer | Replace Box Office with Production in AD and in the separate cloud group. Keep the current license. |
| Sam Cruz | Departure | Disable the AD account, remove the two managed Production memberships and release the direct license. Keep unrelated memberships visible for separate review. |
| Alex Bell | No change | Keep the usher’s accounts, memberships and badge identical. No license is needed. |

### Run with PowerShell 7.2 or later

From the repository root, run the following commands. The PowerShell exercise has no module dependencies.

```powershell
pwsh -NoProfile -File ./Test-IdentityLab.ps1
$run = pwsh -NoProfile -File ./Invoke-IdentityLab.ps1 | ConvertFrom-Json
$run.actions | Format-Table kind, user, target -AutoSize
$run.seats
$run.rerunActions.Count
```

The [test script](Test-IdentityLab.ps1) checks all 12 actions in order and compares every resulting record against the expected state. Six blocked scenarios and nine malformed rosters must return no actions. Role policies require a Boolean `licensed` value and one group identifier per directory. Surrounding whitespace in identifiers is rejected. The [planner](Invoke-IdentityLab.ps1) works on a copy. The checked-in roster stays unchanged.

| Checkpoint | Expected evidence |
| --- | --- |
| Active Directory | 6 changes covering the staged hire, group changes and disabled departure |
| Simulated synchronization | Each staff ID links to the expected fictional Entra object ID before cloud work begins |
| Cloud groups | 4 changes to assigned memberships in cloud-managed groups |
| Microsoft 365 | 1 removal followed by 1 assignment of the same SKU. Both seats are in use at the end |
| Second pass | 0 additional actions, with the same final records |

## Check the request objects

The optional verifier needs the .NET 8 SDK. The first package restore requires internet access to NuGet. After that, the compiled verifier runs offline.

```powershell
dotnet restore contracts --locked-mode
dotnet build contracts -c Release --no-restore
pwsh -NoProfile -File ./Invoke-IdentityLab.ps1 | dotnet run --project contracts --no-build -c Release
```

The [verifier](contracts/Program.cs) checks the AD distinguished names, group membership changes and account flags in .NET directory request objects. It also builds Microsoft Graph SDK requests for membership and license changes and checks their paths, HTTP methods and bodies. It requires at least one request of each of the eight action types. The PowerShell tests above check the precise assignments and sequence.

The [workflow](.github/workflows/identity.yml) compares the result with the saved example on Windows Server 2022 and Ubuntu, then removes the license release to check that the verifier rejects the missing action type.

## What the exercise models

- **Group ownership.** AD roles and cloud roles have separate groups. The exercise never tries to edit an AD-managed group through Graph. See Microsoft’s [group source of authority](https://learn.microsoft.com/en-us/entra/identity/hybrid/how-to-group-source-of-authority-configure), [add member](https://learn.microsoft.com/en-us/graph/api/group-post-members?view=graph-rest-1.0) and [remove member](https://learn.microsoft.com/en-us/graph/api/group-delete-members?view=graph-rest-1.0) references.
- **Licensing.** One fictional SKU has two directly assigned seats. The roster allows US and CA locations. The model excludes group-based licensing, service plan conflicts and any service provisioning delay. See [usage location prerequisites](https://learn.microsoft.com/en-us/microsoft-365/enterprise/assign-licenses-to-user-accounts-with-microsoft-365-powershell?view=o365-worldwide) and [assignLicense](https://learn.microsoft.com/en-us/graph/api/user-assignlicense?view=graph-rest-1.0).
- **Account state.** The fixture uses only normal and disabled normal accounts. The new hire remains staged. The exercise does not create credentials, activate accounts or simulate sign-in. See [Microsoft’s account flag reference](https://learn.microsoft.com/en-us/troubleshoot/windows-server/active-directory/useraccountcontrol-manipulate-account-properties).

The sync checkpoint is a local matching rule. This lab cannot verify live synchronization, real directory policies, tenant permissions, mailbox availability or service-side acceptance. Discarding a failed in-memory plan makes no guarantee that a live deployment could roll back multiple services together.
