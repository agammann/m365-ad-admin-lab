# Practice a staffing change

All staff and records are fictional. Each invocation starts with the same [roster](data/roster.json).

**Run in a browser.** With write access to this repository or a fork, open **Actions → Identity lab → Run workflow**. Pick a practice case, start the workflow and open the run summary. Both runners check the full default exercise and report the selected case separately. For a blocked case, a green run means the lab correctly withheld the plan.

**Run locally.** Use PowerShell 7.2 or later from the repository root. The exercises below need no .NET package restore.

## 1. Inspect the plan before doors open

Which account should keep its license? Which direct license should move?

```powershell
$staff = Get-Content ./data/roster.json -Raw | ConvertFrom-Json
$run = pwsh -NoProfile -File ./Invoke-IdentityLab.ps1 | ConvertFrom-Json
$staff.roster | Format-Table id, name, role, cloudId
$run.actions | Where-Object kind -like 'License*' | Format-Table
$run.state.ad | Format-Table id, userAccountControl, groups
```

<details>
<summary>Compare your findings</summary>

Jules (S02) keeps a seat through the transfer. Sam (S03) releases one before Casey (S01) receives it. The seat count briefly falls from two to one and returns to two. The new hire is staged and the departing employee is disabled. The two accounts have different memberships and licensing even though both AD records have the disabled flag.

</details>

## 2. Explain the synchronization boundary

```powershell
$run.actions | Select-Object -First $run.syncAfterActions | Format-Table
$run.actions | Select-Object -Skip $run.syncAfterActions | Format-Table
$run.state.cloud | Format-Table anchor, objectId, usageLocation
```

The first six actions identify AD records by distinguished name. The cloud actions use object IDs. Compare an employee’s staff ID to the cloud anchor and the expected object ID in the roster. A matching display name alone is insufficient.

## 3. Diagnose a blocked change

Run one of these scenarios. The failure is intentional. Check for exit code 1, `verified: false`, an empty `actions` array and no `state` property.

```powershell
pwsh -NoProfile -File ./Invoke-IdentityLab.ps1 -Scenario NoSeats
$LASTEXITCODE
```

| Scenario | Question for the operator |
| --- | --- |
| `NoSeats` | A third employee now needs a license. Can the plan fit into two seats? |
| `Duplicate` | Can two records with the same identifier be reconciled safely? |
| `BadLocation` | Which existing record is missing its usage location? |
| `Unsynced` | Should cloud changes proceed before the matching record is ready? |
| `Mismatch` | Does the existing cloud anchor correspond to the expected staff ID? |
| `Inactive` | Should a transfer proceed when the employee’s existing account is disabled? |

<details>
<summary>What to record in the handoff</summary>

Capture the failed condition and withhold the plan. In the capacity case, the roster requires three seats even after Sam’s departure. A single license transfer cannot make a third seat. For a missing location, verify the correct location before preparing an assignment. For identity conflicts or an inactive account, confirm the personnel record and the expected directory state before proceeding.

</details>

## 4. Verify the handoff

Run `pwsh -NoProfile -File ./Test-IdentityLab.ps1`. Inspect the [saved result](example.json) for the empty `rerunActions` list. The planner applied the same roster to the **resulting** in-memory state and found no additional work. Running the command in a new process starts the entire exercise again.

The departure preserves unrelated memberships for another owner to review. The exercise covers the venue’s assigned role groups and one SKU. It cannot establish that all organizational access has been removed.
