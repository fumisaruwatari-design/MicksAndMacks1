#=====================Logging Function================================

function Write-ServerLog {
    param(
        [string]$FunctionTask
    )

    $LogFolder = "C:\myLogs"
    $LogFile = "C:\myLogs\system_admin.log"

    if (!(Test-Path $LogFolder)) {
        New-Item -Path $LogFolder -ItemType Directory | Out-Null
    }

    $DateTime = Get-Date -Format "yyyy-MM-dd HH:mm:ss"

    Add-Content -Path $LogFile -Value "$DateTime - $FunctionTask"
}


function Test-Server {
    Write-Host "Testing Server connection..."

    Write-ServerLog -FunctionTask "Test function started"

    Write-Host "Server connection and logging test completed."

    Write-ServerLog -FunctionTask "Test function completed"
}

#Export-ModuleMember -Function @('Write-ServerLog', 'Test-Server')
#Get-Command Write-ServerLog, Test-Server



#=====================Domain Controller promotion=============================

function Promote-DC {

    $DomainName = "FSmicksandmacks.local"

    $adminPass = Read-Host "Enter DSRM password" -AsSecureString

    Install-WindowsFeature AD-Domain-Services -IncludeManagementTools

    Import-Module ADDSDeployment

    Install-ADDSForest `
        -DomainName $DomainName `
        -CreateDnsDelegation:$false `
        -DomainMode WinThreshold `
        -ForestMode WinThreshold `
        -InstallDNS `
        -DatabasePath "C:\Windows\NTDS" `
        -SafeModeAdministratorPassword $adminPass `
        -Force
}



#Import-Module "C:\Users\Administrator\Documents\MicksAndMacks\adModules\system_admin.psm1" -Force
#Get-Command Write-ServerLog, Test-Server, Promote-DC
<#after exit
Invoke-Command -ComputerName 192.168.100.20 -Credential $cred -ScriptBlock {
    Import-Module "C:\Users\Administrator\Documents\MicksAndMacks\adModules\system_admin.psm1" -Force
    Promote-DC
}
Get-CimInstance Win32_ComputerSystem | Select-Object Name, Domain, PartOfDomain
#>

#=====================Connect to Computer=============================
function Connect-ToComputer {
    param(
        [Parameter(Mandatory = $true)]
        [string]$ComputerName
    )

    $Credential = Get-Credential

    Enter-PSSession -ComputerName $ComputerName -Credential $Credential
}

Export-ModuleMember -Function Connect-ToComputer

Export-ModuleMember -Function @(
    'Write-ServerLog',
    'Test-Server',
    'Promote-DC'
    'Connect-ToComputer'
)
#Create CSV Files
#=====================Create AD OU=============================

function create-adou {
    param(
        [string]$csvPath
    )

    $users = Import-Csv -Path $csvPath
    $domainDN = (Get-ADDomain).DistinguishedName

    $ouNames = $users.OUName | Select-Object -Unique

    foreach ($ouName in $ouNames) {

        $existingOU = Get-ADOrganizationalUnit `
            -Filter "Name -eq '$ouName'" `
            -SearchBase $domainDN `
            -SearchScope OneLevel

        if (!$existingOU) {

            New-ADOrganizationalUnit `
                -Name $ouName `
                -Path $domainDN

            Write-Host "OU $ouName created successfully."
        }
        else {
            Write-Host "OU $ouName already exists."
        }
    }
}

#=====================Create AD Users from CSV=============================

function create-aduser {
    param(
        [string]$csvPath
    )

    $users = Import-Csv -Path $csvPath
    $domain = Get-ADDomain

    foreach ($user in $users) {

        $samaccountname = $user.SamAccountName

        if (check-aduser -samaccountname $samaccountname) {
            Write-Host "User $samaccountname already exists."
            continue
        }

        $ou = Get-ADOrganizationalUnit `
            -Filter "Name -eq '$($user.OUName)'" `
            -SearchBase $domain.DistinguishedName `
            -SearchScope OneLevel

        if (!$ou) {
            Write-Host "OU $($user.OUName) does not exist."
            continue
        }

        $fullname = "$($user.FirstName) $($user.Surname)"
        $principalname = "$samaccountname@$($domain.DNSRoot)"

        $password = Read-Host "Enter password for $samaccountname" -AsSecureString

        New-ADUser `
            -GivenName $user.FirstName `
            -Surname $user.Surname `
            -Name $fullname `
            -SamAccountName $samaccountname `
            -UserPrincipalName $principalname `
            -Path $ou.DistinguishedName `
            -AccountPassword $password `
            -Enabled $true

        Write-Host "User $samaccountname created successfully."
    }
}

#=====================Join Computer To Domain=====================

function Join-ComputerToDomain {
    param(
        [string]$trgIPAddress
    )

    # Check if the target computer is reachable
    if (Test-NetConnection -ComputerName $trgIPAddress -Port 5985 -InformationLevel Quiet) {

        Write-Host "Computer is reachable."

        # Get local administrator credentials
        $localCredential = Get-Credential -Message "Enter local administrator credentials"

        # Get domain administrator credentials
        $domainCredential = Get-Credential -Message "Enter domain administrator credentials"

        # Get domain name
        $domainName = (Get-ADDomain).DNSRoot

        # Join the computer to the domain
        Add-Computer -ComputerName $trgIPAddress `
            -DomainName $domainName `
            -LocalCredential $localCredential `
            -Credential $domainCredential `
            -PassThru

    }
    else {
        Write-Host "Computer is not reachable from Server1."
    }
}


#=====================Configure DHCP Service=====================

function Configure-DHCP-Service {

    $networkIP = "10.1.1.0"

    # Check DHCP Windows Feature
    function Get-DHCP-WindowsFeature {
        $feature = Get-WindowsFeature -Name DHCP

        if (-not $feature.Installed) {
            Install-WindowsFeature DHCP -IncludeManagementTools
            Write-Host "DHCP feature installed"
        }
        else {
            Write-Host "DHCP feature is already installed"
        }
    }

    # Authorize DHCP server in Active Directory
    function Authorize-This-Server {
        $authorizedServer = Get-DhcpServerInDC |
            Where-Object { $_.IPAddress -eq "10.1.1.1" }

        if (-not $authorizedServer) {
            Add-DhcpServerInDC `
                -DnsName "SERVER1.FSmicksandmacks.local" `
                -IPAddress "10.1.1.1"

            Write-Host "DHCP server authorized"
        }
        else {
            Write-Host "DHCP server is already authorized"
        }
    }

    # Check current DHCP settings
    function Get-Current-DHCPSettings {
        Get-DhcpServerv4Scope
    }

    # Create DHCP IP range
    function Set-IPRanges-ForClients {
        $scope = Get-DhcpServerv4Scope |
            Where-Object { $_.ScopeId -eq $networkIP }

        if (-not $scope) {
            Add-DhcpServerv4Scope `
                -Name "10.1.1.0" `
                -StartRange "10.1.1.100" `
                -EndRange "10.1.1.200" `
                -SubnetMask "255.255.255.0" `
                -State Active

            Write-Host "DHCP scope created"
        }
        else {
            Write-Host "DHCP scope already exists"
        }
    }

    # Configure DHCP client options
    function Set-DHCP-Client-Option {
        Set-DhcpServerv4OptionValue `
            -ScopeId $networkIP `
            -Router "10.1.1.2" `
            -DnsServer "10.1.1.1" `
            -DnsDomain (Get-ADDomain).DNSRoot

        Write-Host "DHCP client options configured"
    }

    # Run DHCP configuration functions
    Get-DHCP-WindowsFeature

    Authorize-This-Server

    Write-Host "Checking current DHCP settings..."
    Get-Current-DHCPSettings

    Set-IPRanges-ForClients
    Set-DHCP-Client-Option

    Write-Host "DHCP configuration completed"
}


#=====================Top Ten System Errors Function=====================

function Get-TopTenSystemErrors {
    param(
        [string]$IPAddress
    )

    $LogFolder = "C:\myLogs"
    $LogFile = "C:\myLogs\toptenerrors.txt"

    if (!(Test-Path $LogFolder)) {
        New-Item -Path $LogFolder -ItemType Directory | Out-Null
    }

    Write-Host "Checking system errors on $IPAddress..."

    Get-WinEvent -ComputerName $IPAddress `
        -FilterHashtable @{
            LogName = 'System'
            Level = 2
        } -MaxEvents 10 |
        Select-Object TimeCreated, Id, ProviderName, LevelDisplayName, Message |
        Format-List |
        Out-File -FilePath $LogFile -Encoding UTF8

    Write-Host "Top ten system errors saved to $LogFile"
}


#=====================Disk Cleanup Scheduled Task=====================

function Register-DiskCleanupTask {
    param(
        [string]$IPAddress = "localhost"
    )

    $CreateTask = {
        $TaskName = "DailyDiskCleanup"
        $Cleanmgr = "$env:SystemRoot\System32\cleanmgr.exe"

        if (!(Test-Path $Cleanmgr)) {
            throw "Disk Cleanup (cleanmgr.exe) is not installed on this computer."
        }

        $Action = New-ScheduledTaskAction `
            -Execute $Cleanmgr `
            -Argument "/verylowdisk"

        $Trigger = New-ScheduledTaskTrigger `
            -Daily `
            -At "6:00AM"

        $Principal = New-ScheduledTaskPrincipal `
            -UserId "SYSTEM" `
            -LogonType ServiceAccount `
            -RunLevel Highest

        Register-ScheduledTask `
            -TaskName $TaskName `
            -Action $Action `
            -Trigger $Trigger `
            -Principal $Principal `
            -Description "Run Disk Cleanup every day at 6 AM" `
            -Force

        Write-Host "Daily Disk Cleanup task registered successfully."
    }

    if ($IPAddress -eq "localhost" -or $IPAddress -eq "127.0.0.1") {
        & $CreateTask
    }
    else {
        $Credential = Get-Credential

        Invoke-Command `
            -ComputerName $IPAddress `
            -Credential $Credential `
            -ScriptBlock $CreateTask
    }
}

Export-ModuleMember -Function @(
    'Write-ServerLog',
    'Test-Server',
    'Promote-DC',
    'Connect-ToComputer',
    'check-aduser',
    'create-adou',
    'create-aduser',
    'Join-ComputerToDomain',
    'Configure-DHCP-Service',
    'Get-TopTenSystemErrors',
    'Register-DiskCleanupTask'
)

<##=========================GPO===================================

$gpoName = "Disable Control Panel"
 New-GPO -Name $gpoName -Comment "This GPO diables the Control Panel for a client"
 Set-GPRegistryValue -Name $gpoName `
 -Key "HKCU\software\Microsoft\Windows\CurrentVersion\Policies\Explorer" `
 -ValueName "NoControlPanel" `
 -Type DWord `
 -Value 1

 (Get-ADOrganizationalUnit).DistinguishedName
 New-GPLink -Name $gpoName -Target "OU=HR,$((Get-ADDomain).DistinguishedName)"

 function get-myName{
    function get-myFirstname{
        return "Fumika"
    }
    get-myFirstname
 }

 Write-Host get-myName

 function configure-dhcp-service{
    $networkIP = "192.168.100.0"
    function get-this-serverIPAddr{
        return  ((Get-NetIPAddress -AddressFamily IPv4) | Where-Object{
            $_.InterfaceAlias -notlike "*Loopback*"
            }).IPAddress
    }
    function get-dhcp-windowsFeature{
        $feature = Get-WindowsFeature -Name DHCP
        if(-not $feature.Installed -eq $true){
            Install-WindowsFeature -Name DHCP -IncludeManagementTools
            Write-Host "dhcp feature installed" -ForegroundColor Green
        }
    }
    function authorize-this-server{
        Add-DhcpServerInDc -dnsname ((Get-ADDomain).InfrastructureMaster)
        -IPAddress (get-this-serverIPAddr)
    }
    function set-ipranges-forClients{
        Add-dhcpserver4scope `
        -name $networkIP `
        -startrange "192.168.100.80" `
        -endrange "192.168.100.100" `
        -subnetMask = "255.255.255.0" `
        -state active

        Add-DhcpServer4Scope -Name "192.168.100.0" -StartRange "192.168.100.150" -EndRange "192.168.100.16" -SubnetMask "255.255.255.0" 
    }
    function set-dhcp-client-option{
        -scopeid $networkIP `
        -dnsserver (get-this-serverIPAddr) `
        -dnsDomain ((Get-ADForest).rootdomain)
    }
    #Called 1st
    #Write-Host "Running install windows feature"
    #get-dhcp-windowsFeature
    #Called 2nd
    #Write-Host "Running authorize"
    #authorize-this-server
    #Called 3rd
    Write-Host "Running iprange"
    set-ipranges-forClients
    #Called 4th
    Write-Host "Running client option"
    set-dhcp-client-option
    #Called 5th
    Write-Host "restarting"
    Restart-Service dhcp
}

 configure-dhcp-service
 (Get-ADDomain).InfrastructureMaster
 #>

