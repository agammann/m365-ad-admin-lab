#requires -Version 7.2
param([string]$Scenario = 'Default')
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$identityMismatch = 'No cloud record matches both the staff anchor and expected object ID'
$incompleteSync = 'The matching cloud record is not marked as synced'

function Assert-Unique($Values) {
    $seen = @{}
    foreach ($v in $Values) {
        if ($v -isnot [string] -or !$v.Trim() -or $seen.ContainsKey($v)) {
            throw 'Duplicate or missing identifier'
        }
        if ($v -cne $v.Trim()) { throw 'Identifier has surrounding whitespace' }
        $seen[$v] = $true
    }
}

function Assert-Guid([string]$Value) {
    if ([guid]::ParseExact($Value, 'D') -eq [guid]::Empty) { throw 'Zero GUID' }
}

function Get-StaffDn($Person) {
    "CN=$($Person.name),OU=Staff,DC=venue,DC=example"
}

function Test-Inputs($State) {
    $staff = $lab.roster
    if ($lab.sku -isnot [string]) { throw 'Invalid SKU' }
    foreach ($p in $staff) {
        if ($p.id -isnot [string] -or $p.name -isnot [string] -or
            $p.upn -isnot [string] -or $p.cloudId -isnot [string]) {
            throw 'Invalid staff identity'
        }
    }
    Assert-Unique $staff.id
    Assert-Unique $staff.name
    Assert-Unique $staff.upn
    Assert-Unique (@($staff.cloudId) + $cloudGroups + $lab.sku)
    Assert-Unique $adGroups
    foreach ($id in @($staff.cloudId) + $cloudGroups + $lab.sku) { Assert-Guid $id }
    foreach ($dn in $adGroups) {
        if ($dn -cnotmatch '^CN=[A-Za-z]+( [A-Za-z]+)*,OU=Groups,DC=venue,DC=example$') {
            throw 'Invalid group DN'
        }
    }
    Assert-Unique $State.ad.id
    Assert-Unique $State.ad.dn
    Assert-Unique $State.ad.upn
    Assert-Unique $State.cloud.anchor
    Assert-Unique $State.cloud.objectId
    foreach ($a in $State.ad) {
        if ($a.groups -isnot [array] -or $a.userAccountControl -isnot [long]) {
            throw 'Invalid AD record'
        }
        Assert-Unique $a.groups
    }
    foreach ($c in $State.cloud) {
        if ($c.groups -isnot [array] -or $c.directLicenses -isnot [array]) {
            throw 'Invalid cloud record'
        }
        Assert-Guid $c.objectId
        Assert-Unique $c.groups
        Assert-Unique $c.directLicenses
        foreach ($id in $c.groups + $c.directLicenses) { Assert-Guid $id }
    }
    foreach ($p in $staff) {
        if ($p.name -cnotmatch '^[A-Za-z]+( [A-Za-z]+)*$' -or
            $p.upn -cnotmatch '^[a-z]+@venue\.example$') { throw 'Invalid staff identity' }
        if ($p.role -cne 'Departed' -and $p.role -cnotin $lab.roles.psobject.Properties.Name) {
            throw 'Unknown role'
        }
        # Only the two supported venue locations are eligible in this fixture.
        if ($p.role -cne 'Departed' -and $p.usageLocation -cnotin 'US','CA') {
            throw 'Invalid usageLocation'
        }
    }
    if ($lab.capacity -isnot [long] -or $lab.capacity -lt 0 -or
        (Get-UsedSeats $State) -gt $lab.capacity) { throw 'Invalid seat capacity' }
}

function Get-UsedSeats($State) {
    @($State.cloud | Where-Object { $lab.sku -in $_.directLicenses }).Count
}

function Add-Action($Kind, $UserId, $Target) {
    $actions.Add([ordered]@{kind=$Kind; user=$UserId; target=$Target})
}

# Only the role catalog confers ownership. Keep other entries and their order.
function Set-Membership($Account, $Directory, $UserId, $Managed, $Wanted) {
    foreach ($group in $Account.groups) {
        if ($group -in $Managed -and $group -ne $Wanted) {
            Add-Action "${Directory}GroupRemove" $UserId $group
            $Account.groups = @($Account.groups -ne $group)
        }
    }
    if ($Wanted -and $Wanted -notin $Account.groups) {
        Add-Action "${Directory}GroupAdd" $UserId $Wanted
        $Account.groups += $Wanted
    }
}

function Invoke-Reconciliation($InputState) {
    # Stage on a JSON copy. Nothing escapes until every phase succeeds.
    $state = $InputState | ConvertTo-Json -Depth 12 | ConvertFrom-Json
    Test-Inputs $state
    $actions = [Collections.Generic.List[object]]::new()
    $jobs = foreach ($p in $lab.roster) {
        $dn = Get-StaffDn $p
        $ad = $state.ad | Where-Object id -eq $p.id
        $leaving = $p.role -ceq 'Departed'
        $role = if (!$leaving) { $lab.roles.($p.role) }
        # Only the declared hire may be prepared while disabled. On a
        # replay the AD record must still carry the explicit staging flag.
        $staged = $p.id -ceq $lab.stagedHireId
        $new = !$ad
        if ($new) {
            if (!$staged -or $leaving -or $dn -in $state.ad.dn -or $p.upn -in $state.ad.upn) {
                throw 'AD identity conflict'
            }
            $ad = [pscustomobject]@{
                id=$p.id; dn=$dn; upn=$p.upn; userAccountControl=514
                pendingActivation=$true; groups=@()
            }
            $state.ad += $ad
            Add-Action AdCreate $dn $p.upn
        }
        if ($ad.dn -cne $dn -or $ad.upn -cne $p.upn -or $ad.userAccountControl -notin 512,514) {
            throw 'AD identity conflict'
        }
        $pending = $ad.psobject.Properties['pendingActivation']
        if ($staged) {
            if ($leaving -or $ad.userAccountControl -ne 514 -or !$pending -or
                $pending.Value -isnot [bool] -or !$pending.Value) { throw 'Invalid staging state' }
        }
        elseif ($pending) { throw 'Invalid staging state' }
        elseif ($leaving -and $ad.userAccountControl -eq 512) {
            $ad.userAccountControl = 514
            Add-Action AdDisable $dn ''
        }
        elseif (!$leaving -and $ad.userAccountControl -ne 512) { throw 'Inactive AD account' }
        $wanted = if (!$leaving) { $role.adGroup }
        Set-Membership $ad Ad $dn $adGroups $wanted
        [pscustomobject]@{person=$p; ad=$ad; new=$new; role=$role; cloud=$null; license=$false}
    }

    # Local sync barrier. Project only new AD users. Existing objects must
    # already match both the immutable source anchor and expected object ID.
    $checkpoint = $actions.Count
    foreach ($job in $jobs) {
        $p = $job.person
        $c = $state.cloud | Where-Object anchor -eq $job.ad.id
        if ($job.new) {
            if ($c -or $p.cloudId -in $state.cloud.objectId) { throw 'Cloud identity conflict' }
            $c = [pscustomobject]@{
                anchor=$job.ad.id; objectId=$p.cloudId; synced=$true
                usageLocation=$p.usageLocation; groups=@(); directLicenses=@()
            }
            $state.cloud += $c
        }
        if (!$c -or $c.objectId -cne $p.cloudId) {
            throw $identityMismatch
        }
        if ($c.synced -isnot [bool] -or !$c.synced) {
            throw $incompleteSync
        }
        # AD eligibility was checked above. Departures have no desired role.
        if ($job.role) {
            if ($c.usageLocation -cne $p.usageLocation) { throw 'Invalid usageLocation' }
            $job.license = $job.role.licensed
        }
        $job.cloud = $c
    }

    # Count all holders, including any outside the roster. Release first
    # even if the new hire comes first in the input.
    foreach ($job in $jobs) {
        $c = $job.cloud
        $wanted = if ($job.role) { $job.role.cloudGroup }
        Set-Membership $c Cloud $c.objectId $cloudGroups $wanted
        if (!$job.license -and $lab.sku -in $c.directLicenses) {
            $c.directLicenses = @($c.directLicenses -ne $lab.sku)
            Add-Action LicenseRemove $c.objectId $lab.sku
        }
    }
    foreach ($job in $jobs) {
        $c = $job.cloud
        if ($job.license -and $lab.sku -notin $c.directLicenses) {
            if ((Get-UsedSeats $state) -ge $lab.capacity) { throw 'No seats available' }
            $c.directLicenses += $lab.sku
            Add-Action LicenseAdd $c.objectId $lab.sku
        }
    }
    [ordered]@{actions=$actions.ToArray(); syncAfterActions=$checkpoint; state=$state}
}

try {
    $lab = Get-Content -Raw (Join-Path $PSScriptRoot 'data/roster.json') | ConvertFrom-Json
    # Check each binding before member enumeration can flatten array values.
    foreach ($entry in $lab.roles.psobject.Properties) {
        $role = $entry.Value
        if (!$role -or !$role.psobject.Properties['licensed'] -or $role.licensed -isnot [bool] -or
            !$role.psobject.Properties['adGroup'] -or $role.adGroup -isnot [string] -or
            !$role.psobject.Properties['cloudGroup'] -or $role.cloudGroup -isnot [string]) {
            throw 'Invalid role policy'
        }
    }
    $roles = $lab.roles.psobject.Properties.Value
    $adGroups = @($roles.adGroup)
    $cloudGroups = @($roles.cloudGroup)
    switch -CaseSensitive ($Scenario) {
        'Default' {}
        NoSeats { $lab.roster[3].role = 'Production' }
        Duplicate { $lab.prior.cloud += $lab.prior.cloud[0] }
        BadLocation { $lab.prior.cloud[0].usageLocation = '' }
        Unsynced { $lab.prior.cloud[0].synced = $false }
        Mismatch { $lab.prior.cloud[0].anchor = 'S99' }
        Inactive { $lab.prior.ad[0].userAccountControl = 514 }
        default { throw 'Unknown scenario' }
    }
    $result = Invoke-Reconciliation $lab.prior
    $again = Invoke-Reconciliation $result.state
    $before = $result.state | ConvertTo-Json -Depth 12 -Compress
    $after = $again.state | ConvertTo-Json -Depth 12 -Compress
    if ($again.actions.Count -ne 0 -or $before -cne $after) { throw 'State did not converge' }
    $result.seats = [ordered]@{capacity=$lab.capacity; used=(Get-UsedSeats $result.state)}
    $result.rerunActions = $again.actions
    $result.rerunState = $again.state
    $result.verified = $true
    $result | ConvertTo-Json -Depth 12
    exit 0
}
catch {
    # Only our literal validation errors are safe to include in the report.
    $reason = 'Invalid lab input'
    if ($_.Exception -is [System.Management.Automation.RuntimeException] -and
        $_.Exception.WasThrownFromThrowStatement) { $reason = $_.Exception.Message }
    $failure = [ordered]@{actions=@(); verified=$false; error=$reason}
    if ($reason -cin @($identityMismatch, $incompleteSync)) {
        $failure.error = 'Missing or mismatched sync'
        $failure.diagnostic = $reason
    }
    $failure | ConvertTo-Json
    exit 1
}
