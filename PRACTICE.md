# Practice a staffing change

[Back to the lab](README.md) · [Starting roster](data/roster.json) · [Expected result](example.json)

Choose a way to work through the exercise.

- **Read the evidence.** Open the roster and the saved result side by side. Follow employee IDs `S01` through `S04` from the roster to each cloud record’s `anchor`.
- **Run in GitHub.** With write access to this repository or a fork, open [Actions → Identity lab](https://github.com/agammann/m365-ad-admin-lab/actions/workflows/identity.yml) in your own copy and select **Run workflow**. Choose a practice case and open the run summary. Both runners test the default plan first. A green run for a blocked case means the planner withheld the changes as expected.
- **Run locally.** Complete the [PowerShell setup](README.md#run-the-lab) and stay in the repository root. No .NET SDK is needed for these exercises.

## 1. Distinguish the two disabled accounts

```powershell
$run = pwsh -NoProfile -File ./Invoke-IdentityLab.ps1 | ConvertFrom-Json
$run.state.ad | Select-Object id, userAccountControl, pendingActivation, groups | Format-List
```

Two accounts have the same disabled flag. Which one should receive a license? Which membership is outside the scope of this change?

<details>
<summary>Check the account decisions</summary>

Casey (`S01`) has `pendingActivation` set to `true` and is the designated hire. Sam (`S03`) has departed. Both accounts have the flag value `514`, but only Casey is being prepared for a role. Sam’s Book Club membership remains visible for its owner to review. The lab does not certify that every organizational entitlement has been revoked.

</details>

## 2. Find the boundary between directories

Continue in the same session. Which record connects the two sets of changes?

```powershell
$run.actions | Select-Object -First $run.syncAfterActions | Format-List
$run.actions | Select-Object -Skip $run.syncAfterActions | Format-List
$run.state.cloud | Format-Table anchor, objectId, usageLocation
```

<details>
<summary>Check the identity match</summary>

The first six actions use AD distinguished names. The cloud actions use object IDs. Jules’s staff ID `S02` must match the cloud anchor and the object ID must match the roster’s `cloudId`. A matching display name alone is insufficient.

</details>

## 3. Diagnose a blocked plan

Replace `NoSeats` with any case below. Exit 1 is intentional. Each invocation starts from the same fictional data.

```powershell
pwsh -NoProfile -File ./Invoke-IdentityLab.ps1 -Scenario NoSeats
$LASTEXITCODE
```

The failure report deliberately omits the proposed state. Inspect the [scenario switch in the planner](Invoke-IdentityLab.ps1) to see which record changed in memory.

Compare the `diagnostic` field for the two cases that return `Missing or mismatched sync`. In `Unsynced`, the identity matches but synchronization is incomplete. In `Mismatch`, the planner cannot match the staff anchor and expected cloud object ID to the same record.

| Scenario | What changed | What to verify before retrying |
| --- | --- | --- |
| `NoSeats` | Alex also needs a Production license. | Three employees need seats and only two exist. Check allocation or capacity. |
| `Duplicate` | Jules’s cloud record appears twice. | Confirm that each employee maps to one record. |
| `BadLocation` | Jules’s cloud usage location is blank. | Verify the correct location against the roster. |
| `Unsynced` | Jules’s record is marked unsynced. | Check that synchronization has completed. |
| `Mismatch` | Jules’s anchor changes from `S02` to `S99`. | Reconcile the staff ID and cloud object ID. |
| `Inactive` | Jules’s existing AD account is disabled. | Confirm the account status before preparing a transfer. |

## 4. Confirm the handoff

```powershell
pwsh -NoProfile -File ./Test-IdentityLab.ps1
```

The suite expects the original roster to remain unchanged. In [the default result](example.json), compare `state` with `rerunState` and look for `rerunActions` equal to `[]`. A second pass over the resulting records should never allocate another license.
