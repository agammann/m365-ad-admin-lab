#requires -Version 7.2
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
# Negative cases deliberately return exit 1 on newer PowerShell versions too.
$PSNativeCommandUseErrorActionPreference = $false

function Assert($Condition, $Description) {
    if (!$Condition) { throw "Failed: $Description" }
}

function Invoke-Case($Name, $ExpectedExit, $Root = $PSScriptRoot, $Scenario = $Name) {
    $scriptFile = Join-Path $Root 'Invoke-IdentityLab.ps1'
    $lines = & pwsh -NoProfile -File $scriptFile -Scenario $Scenario
    Assert ($LASTEXITCODE -eq $ExpectedExit) "$Name exit code"
    $json = $lines -join "`n"
    Assert ($json.TrimStart().StartsWith('{')) "$Name object"
    $report = $json | ConvertFrom-Json
    Assert ($report.actions -is [array]) "$Name actions array"
    $report
}

function ConvertTo-CompactJson($Value) {
    ConvertTo-Json -InputObject $Value -Depth 12 -Compress
}

try {
    $raw = Get-Content -Raw (Join-Path $PSScriptRoot 'data/roster.json')
    $fixture = $raw | ConvertFrom-Json
    $report = Invoke-Case Default 0
    Assert ($report.verified -eq $true -and $report.syncAfterActions -eq 6) 'sync checkpoint'
    Assert ((ConvertTo-CompactJson $report.rerunActions) -ceq '[]') 'second pass'
    Assert ($report.seats.used -eq 2 -and $report.seats.capacity -eq 2) 'seat accounting'

    # Specify the complete change list independently of the planner.
    $hire, $move, $leave, $same = $fixture.roster
    $box = $fixture.roles.'Box Office'
    $production = $fixture.roles.Production
    $dn = 'CN=Casey Park,OU=Staff,DC=venue,DC=example'
    $jules = $fixture.prior.ad[0].dn
    $sam = $fixture.prior.ad[1].dn
    $expected = @(
        "AdCreate|$dn|casey@venue.example"
        "AdGroupAdd|$dn|$($box.adGroup)"
        "AdGroupRemove|$jules|$($box.adGroup)"
        "AdGroupAdd|$jules|$($production.adGroup)"
        "AdDisable|$sam|"
        "AdGroupRemove|$sam|$($production.adGroup)"
        "CloudGroupAdd|$($hire.cloudId)|$($box.cloudGroup)"
        "CloudGroupRemove|$($move.cloudId)|$($box.cloudGroup)"
        "CloudGroupAdd|$($move.cloudId)|$($production.cloudGroup)"
        "CloudGroupRemove|$($leave.cloudId)|$($production.cloudGroup)"
        "LicenseRemove|$($leave.cloudId)|$($fixture.sku)"
        "LicenseAdd|$($hire.cloudId)|$($fixture.sku)"
    )
    Assert ($report.actions.Count -eq $expected.Count) 'action count'
    for ($i = 0; $i -lt $expected.Count; $i++) {
        $a = $report.actions[$i]
        Assert (($a.psobject.Properties.Name -join ',') -ceq 'kind,user,target') "keys $i"
        Assert ($a.kind -is [string] -and $a.user -is [string] -and $a.target -is [string]) "types $i"
        Assert ("$($a.kind)|$($a.user)|$($a.target)" -ceq $expected[$i]) "action $i"
    }

    # Start with the input and edit only the fields expected to change.
    # Full comparison covers badges, unrelated groups and the unchanged usher.
    $wanted = $fixture.prior
    $wanted.ad[0].groups = @($production.adGroup)
    $wanted.cloud[0].groups = @($production.cloudGroup)
    $wanted.ad[1].userAccountControl = 514
    $wanted.ad[1].groups = @('CN=Book Club,OU=Groups,DC=venue,DC=example')
    $wanted.cloud[1].groups = @('c704ed8a-22da-4dea-bce2-000000000015')
    $wanted.cloud[1].directLicenses = @()
    $wanted.ad += [ordered]@{
        id='S01'; dn=$dn; upn='casey@venue.example'; userAccountControl=514
        pendingActivation=$true; groups=@($box.adGroup)
    }
    $wanted.cloud += [ordered]@{
        anchor='S01'; objectId=$hire.cloudId; synced=$true; usageLocation='US'
        groups=@($box.cloudGroup); directLicenses=@($fixture.sku)
    }
    Assert ((ConvertTo-CompactJson $report.state) -ceq (ConvertTo-CompactJson $wanted)) 'complete state'

    Assert ((ConvertTo-CompactJson $report.rerunState) -ceq (ConvertTo-CompactJson $wanted)) 'complete second state'
    $staged = @($report.rerunState.ad | Where-Object { $_.psobject.Properties['pendingActivation'] })
    Assert ($staged.Count -eq 1 -and $staged[0].id -ceq 'S01' -and
        $staged[0].userAccountControl -eq 514 -and $staged[0].pendingActivation) 'only Casey staged on rerun'

    $failures = [ordered]@{
        NoSeats='No seats available'
        Duplicate='Duplicate or missing identifier'
        BadLocation='Invalid usageLocation'
        Unsynced='Missing or mismatched sync'
        Mismatch='Missing or mismatched sync'
        Inactive='Inactive AD account'
    }
    foreach ($case in $failures.Keys) {
        $result = Invoke-Case $case 1
        Assert ($result.error -ceq $failures[$case] -and !$result.verified) "$case reason"
        if ($case -eq 'Unsynced') {
            Assert ($result.diagnostic -ceq 'The matching cloud record is not marked as synced') "$case diagnostic"
        }
        if ($case -eq 'Mismatch') {
            Assert ($result.diagnostic -ceq 'No cloud record matches both the staff anchor and expected object ID') "$case diagnostic"
        }
        Assert ($result.actions.Count -eq 0 -and 'state' -notin $result.psobject.Properties.Name) "$case rollback"
    }
    # Exercise invalid policies and IDs without modifying the checked-in roster.
    $invalid = [ordered]@{
        ArraySku = { $copy.sku = @($copy.sku) }
        ArrayName = { $copy.roster[0].name = @($copy.roster[0].name) }
        StringControl = { $copy.prior.ad[0].userAccountControl = '512' }
        NullAdGroups = { $copy.prior.ad[2].groups = $null }
        NullCloudGroups = { $copy.prior.cloud[2].groups = $null }
        StringLicense = { $copy.roles.Production.licensed = 'false' }
        NullLicense = { $copy.roles.Production.licensed = $null }
        MissingLicense = { $copy.roles.Production.psobject.Properties.Remove('licensed') }
        EmptyAdGroup = { $copy.roles.Production.adGroup = @() }
        EmptyCloudGroup = { $copy.roles.Production.cloudGroup = @() }
        NullGroup = { $copy.roles.Production.adGroup = $null }
        MissingGroup = { $copy.roles.Production.psobject.Properties.Remove('cloudGroup') }
        PaddedId = { $copy.roster[0].cloudId = $copy.roster[1].cloudId + ' ' }
        PaddedSeat = { $copy.prior.cloud[1].directLicenses[0] += ' ' }
    }
    $temp = Join-Path ([IO.Path]::GetTempPath()) ('identity-lab-' + [guid]::NewGuid().ToString('N'))
    $created = New-Item -ItemType Directory -Path $temp
    try {
        $data = $created.CreateSubdirectory('data')
        Copy-Item -LiteralPath (Join-Path $PSScriptRoot 'Invoke-IdentityLab.ps1') -Destination $temp
        foreach ($case in $invalid.Keys) {
            $copy = $raw | ConvertFrom-Json
            & $invalid[$case]
            ConvertTo-CompactJson $copy | Set-Content -LiteralPath (Join-Path $data.FullName 'roster.json')
            $result = Invoke-Case $case 1 -Root $temp -Scenario Default
            Assert ($result.error -and $result.verified -is [bool] -and !$result.verified) "$case blocked"
            Assert ($result.actions.Count -eq 0 -and 'state' -notin $result.psobject.Properties.Name) "$case rollback"
        }
    }
    finally {
        Remove-Item -LiteralPath $created.FullName -Recurse -Force
    }
    # The browser practice roster is separate from the recorded planner.
    $preview = Get-Content -Raw (Join-Path $PSScriptRoot 'docs/try-it.html')
    Assert ($preview.Contains("seat.setAttribute('aria-label','Current seat for '+name);")) 'practice seat checkbox includes staff name'
    Assert ((Get-Content -Raw (Join-Path $PSScriptRoot 'data/roster.json')) -ceq $raw) 'fixture unchanged'
    "PASS: 12 ordered actions, complete state, seats, convergence and 6 failure cases plus $($invalid.Count) invalid rosters"
    exit 0
}
catch {
    $reason = 'Test execution failed'
    if ($_.Exception.Message.StartsWith('Failed: ')) { $reason = $_.Exception.Message }
    [Console]::Error.WriteLine($reason)
    exit 1
}
