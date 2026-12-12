<#
.SYNOPSIS
    Builds the Ghost Accounting OU structure, groups and users from a CSV.
.DESCRIPTION
    Safe to run more than once: anything that already exists is reported and left alone.
    Supports -WhatIf to show every change without making it.
    Passwords are never read from the CSV. The script prompts once for an initial user
    password and once for an initial admin password; users must change them at first sign-in.
.EXAMPLE
    .\New-GhostDirectory.ps1 -CsvPath C:\adlab\scripts\ghost-users.csv -WhatIf
#>
[CmdletBinding(SupportsShouldProcess)]
param(
    [Parameter(Mandatory)][string]$CsvPath,
    [string]$CompanyOU = 'Ghost'
)

Import-Module ActiveDirectory -ErrorAction Stop
$domain   = Get-ADDomain
$rootDN   = "OU=$CompanyOU,$($domain.DistinguishedName)"
$usersDN  = "OU=Users,$rootDN"
$groupsDN = "OU=Groups,$rootDN"
$adminsDN = "OU=Admins,$rootDN"
$departments = 'Accounting', 'IT', 'Management'

function Add-OUIfMissing([string]$Name, [string]$ParentDN) {
    $dn = "OU=$Name,$ParentDN"
    if (Get-ADOrganizationalUnit -Filter "DistinguishedName -eq '$dn'") {
        Write-Host "exists   OU     $dn"
    } elseif ($PSCmdlet.ShouldProcess($dn, 'Create OU')) {
        New-ADOrganizationalUnit -Name $Name -Path $ParentDN -ProtectedFromAccidentalDeletion $true
        Write-Host "created  OU     $dn" -ForegroundColor Green
    }
}

function Add-GroupMemberIfMissing([string]$Group, [string]$Sam) {
    if (Get-ADGroupMember -Identity $Group | Where-Object SamAccountName -eq $Sam) {
        Write-Host "exists   member $Sam in $Group"
    } elseif ($PSCmdlet.ShouldProcess("$Sam -> $Group", 'Add group member')) {
        Add-ADGroupMember -Identity $Group -Members $Sam
        Write-Host "added    member $Sam in $Group" -ForegroundColor Green
    }
}

function Remove-PartialUser([string]$Sam) {
    # New-ADUser creates the object before it sets the password. If the password is
    # rejected, the account is left behind disabled with no password. Remove it.
    $partial = Get-ADUser -Filter "SamAccountName -eq '$Sam'"
    if ($partial) { Remove-ADUser -Identity $partial -Confirm:$false }
}

# --- Check the CSV before touching the directory -----------------------------
$rows = Import-Csv -Path $CsvPath
$required = 'FirstName', 'LastName', 'SamAccountName', 'Department', 'Title', 'Manager', 'AdminAccount'
$missing = $required | Where-Object { $_ -notin $rows[0].PSObject.Properties.Name }
if ($missing) { throw "CSV is missing column(s): $($missing -join ', ')" }
$badDept = $rows | Where-Object { $_.Department -notin $departments }
if ($badDept) { throw "Unknown department for: $($badDept.SamAccountName -join ', ')" }

# --- OUs ----------------------------------------------------------------------
Add-OUIfMissing $CompanyOU $domain.DistinguishedName
foreach ($ou in 'Users', 'Admins', 'Groups', 'Computers', 'Service Accounts', 'Disabled') {
    Add-OUIfMissing $ou $rootDN
}
foreach ($dept in $departments) { Add-OUIfMissing $dept $usersDN }
foreach ($ou in 'Workstations', 'Servers') { Add-OUIfMissing $ou "OU=Computers,$rootDN" }

# --- Groups: one per department, plus everyone ---------------------------------
foreach ($g in ($departments | ForEach-Object { "GG-$_" }) + 'GG-AllStaff') {
    if (Get-ADGroup -Filter "Name -eq '$g'") {
        Write-Host "exists   group  $g"
    } elseif ($PSCmdlet.ShouldProcess($g, 'Create group')) {
        New-ADGroup -Name $g -GroupScope Global -GroupCategory Security -Path $groupsDN
        Write-Host "created  group  $g" -ForegroundColor Green
    }
}

# --- Passwords: asked for only if a new account will actually be created --------
$newUsers  = $rows | Where-Object { -not (Get-ADUser -Filter "SamAccountName -eq '$($_.SamAccountName)'") }
$newAdmins = $rows | Where-Object { $_.AdminAccount -eq 'Yes' -and
                                    -not (Get-ADUser -Filter "SamAccountName -eq '$($_.SamAccountName).adm'") }
if (-not $WhatIfPreference) {
    if ($newUsers)  { $userPw  = Read-Host -AsSecureString 'Initial password for new user accounts' }
    if ($newAdmins) { $adminPw = Read-Host -AsSecureString 'Initial password for new admin accounts' }
}

# --- Users ----------------------------------------------------------------------
foreach ($r in $rows) {
    $sam = $r.SamAccountName
    if (Get-ADUser -Filter "SamAccountName -eq '$sam'") {
        Write-Host "exists   user   $sam"
    } elseif ($PSCmdlet.ShouldProcess($sam, 'Create user')) {
        try {
            New-ADUser -Name "$($r.FirstName) $($r.LastName)" -GivenName $r.FirstName -Surname $r.LastName `
                -DisplayName "$($r.FirstName) $($r.LastName)" -SamAccountName $sam `
                -UserPrincipalName "$sam@$($domain.DNSRoot)" -Title $r.Title -Department $r.Department `
                -Path "OU=$($r.Department),$usersDN" -AccountPassword $userPw `
                -ChangePasswordAtLogon $true -Enabled $true -ErrorAction Stop
        } catch {
            Remove-PartialUser $sam
            throw "Stopped at $sam. $($_.Exception.Message) The half-created account was removed."
        }
        Write-Host "created  user   $sam" -ForegroundColor Green
    }
    if (-not $WhatIfPreference) {
        Add-GroupMemberIfMissing "GG-$($r.Department)" $sam
        Add-GroupMemberIfMissing 'GG-AllStaff' $sam
    }

    if ($r.AdminAccount -eq 'Yes') {
        $adm = "$sam.adm"
        if (Get-ADUser -Filter "SamAccountName -eq '$adm'") {
            Write-Host "exists   admin  $adm"
        } elseif ($PSCmdlet.ShouldProcess($adm, 'Create admin account')) {
            try {
                New-ADUser -Name "$($r.FirstName) $($r.LastName) (Admin)" -GivenName $r.FirstName `
                    -Surname $r.LastName -DisplayName "$($r.FirstName) $($r.LastName) (Admin)" `
                    -SamAccountName $adm -UserPrincipalName "$adm@$($domain.DNSRoot)" `
                    -Title "$($r.Title) (admin account)" -Path $adminsDN -AccountPassword $adminPw `
                    -ChangePasswordAtLogon $true -Enabled $true -ErrorAction Stop
            } catch {
                Remove-PartialUser $adm
                throw "Stopped at $adm. $($_.Exception.Message) The half-created account was removed."
            }
            Write-Host "created  admin  $adm" -ForegroundColor Green
        }
        if (-not $WhatIfPreference) { Add-GroupMemberIfMissing 'Domain Admins' $adm }
    }
}

# --- Managers: second pass, once everyone exists ---------------------------------
if (-not $WhatIfPreference) {
    foreach ($r in $rows | Where-Object Manager) {
        $user    = Get-ADUser $r.SamAccountName -Properties Manager
        $manager = Get-ADUser $r.Manager
        if ($user.Manager -eq $manager.DistinguishedName) {
            Write-Host "exists   manager $($r.SamAccountName) -> $($r.Manager)"
        } elseif ($PSCmdlet.ShouldProcess($r.SamAccountName, "Set manager to $($r.Manager)")) {
            Set-ADUser $user -Manager $manager
            Write-Host "set      manager $($r.SamAccountName) -> $($r.Manager)" -ForegroundColor Green
        }
    }
}
