#! /usr/bin/env pwsh
#Requires -Version 6
################################################################################
#
#  Copyright (C) 2016 Patrik Jonsson <patrik.jonsson#at#gmail-com>
#  
#  Authors:
#  Patrik Jonsson
#  Tim Riker
#
#  This script is free: you can redistribute it and/or modify
#        it under the terms of the GNU General Public License as published by
#        the Free Software Foundation, either version 3 of the License, or
#        (at your option) any later version.
#
#        This script is distributed in the hope that it will be useful,
#        but WITHOUT ANY WARRANTY; without even the implied warranty of
#        MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the
#        GNU General Public License for more details.
#        You should have received a copy of the GNU General Public License
#        along with this program.  If not, see <http://www.gnu.org/licenses/>
#
#  This script generates a report of the LTM configuration on F5 BigIP's.
#  It started out as pet project to help co-workers know which traffic goes where but grew.
#
#  The html page uses "Data tables" to display and filter tables. It's an open source javascript project.
#  Source: https://datatables.net/
#
################################################################################

[System.Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSAvoidAssignmentToAutomaticVariable','')]
Param(
    $Global:ConfigurationFile = "$PSScriptRoot/bigipreportconfig.xml",
    $Global:CurrentJob = $null,
    $Global:Location = $null
)

Set-StrictMode -Version Latest
if ($null -eq $CurrentJob) {
    # parent process does not have a lb
    $Error.Clear()
    $ErrorActionPreference = "Stop"
    $ProgressPreference = "Continue"
    Set-Location -Path $PSScriptRoot
} elseif ($null -ne $Location) {
    # child process has both lb and location
    $ErrorActionPreference = "SilentlyContinue"
    $ProgressPreference = "SilentlyContinue"
    # PowerShell does not inherit PWD in pre v7
    Set-Location -Path $Location
    $PSScriptRoot = $Location
} else {
    # testing has just lb but no location
    $ErrorActionPreference = "Continue"
    $ProgressPreference = "SilentlyContinue"
    Set-Location -Path $PSScriptRoot
}

# PowerShell does not apply PWD to the IO library
if ([IO.Directory]::GetCurrentDirectory() -ne $PSScriptRoot) {
    [IO.Directory]::SetCurrentDirectory($PSScriptRoot)
}

#Variable used to calculate the time used to generate the report.
$Global:StartTime = Get-Date

$Global:hostname = [System.Net.Dns]::GetHostName()

#case sensitive dictionaries
function c@ {
    New-Object Collections.Hashtable ([StringComparer]::CurrentCulture)
}

#Variables for storing handled error messages
$Global:LoggedErrors = @()

# balancer data for the report
$Global:ReportObjects = c@ {};

# preferences
$Global:Preferences = c@ {}

#No BOM Encoding in the log file
$Global:Utf8NoBomEncoding = New-Object System.Text.UTF8Encoding $False

################################################################################
#
#    Logs to console and file function
#
################################################################################

# default until we load the config
$Global:Outputlevel = "Verbose"
Function log {
    Param ([string]$LogType = "info", [string]$Message = "")

    #Initiate the log header with date and time
    $CurrentTime = $(Get-Date -UFormat "%Y-%m-%d %H:%M:%S")
    $LogHeader = $CurrentTime + ' ' + $($LogType.toUpper()) + ' '

    if ($null -ne $Location) {
        # child processes just log to stdout
        $LogLineDict = [ordered]@{}

        $LogLineDict["datetime"] = $CurrentTime
        $LogLineDict["severity"] = $LogType.toupper()
        $LogLineDict["message"] = $Message

        Write-Output $LogLineDict | ConvertTo-Json -Compress
        return
    }

    # log errors, warnings, info and success to loggederrors.json
    if ($LogType -eq "error" -Or $LogType -eq "warning" -Or $LogType -eq "info" -Or $LogType -eq "success") {
        $LogLineDict = @{}

        $LogLineDict["datetime"] = $CurrentTime
        $LogLineDict["severity"] = $LogType.toupper()
        $LogLineDict["message"] = $Message

        $Global:LoggedErrors += $LogLineDict
    }

    if (Test-Path variable:global:Bigipreportconfig) {
        if ($Global:Bigipreportconfig.Settings.LogSettings.Enabled -eq $true) {
            $LogFilePath = $Global:Bigipreportconfig.Settings.LogSettings.LogFilePath
            $LogLevel = $Global:Bigipreportconfig.Settings.LogSettings.LogLevel

            switch ($Logtype) {
                "error" { [System.IO.File]::AppendAllText($LogFilePath, "$LogHeader$Message`n", $Global:Utf8NoBomEncoding) }
                "warning" { [System.IO.File]::AppendAllText($LogFilePath, "$LogHeader$Message`n", $Global:Utf8NoBomEncoding) }
                "info" { if ($LogLevel -eq "Verbose") { [System.IO.File]::AppendAllText($LogFilePath, "$LogHeader$Message`n", $Global:Utf8NoBomEncoding) } }
                "success" { if ($LogLevel -eq "Verbose") { [System.IO.File]::AppendAllText($LogFilePath, "$LogHeader$Message`n", $Global:Utf8NoBomEncoding) } }
                "verbose" { if ($LogLevel -eq "Verbose") { [System.IO.File]::AppendAllText($LogFilePath, "$LogHeader$Message`n", $Global:Utf8NoBomEncoding) } }
                default { if ($LogLevel -eq "Verbose") { [System.IO.File]::AppendAllText($LogFilePath, "$LogHeader$Message`n", $Global:Utf8NoBomEncoding) } }
            }
        }
    }

    $ConsoleHeader = $CurrentTime + ' '

    switch ($logtype) {
        "error" { Write-Host $("$ConsoleHeader$Message") -ForegroundColor "Red" }
        "warning" { Write-Host $("$ConsoleHeader$Message") -ForegroundColor "Yellow" }
        "info" { if ($OutputLevel -eq "Verbose") { Write-Host $("$ConsoleHeader$Message") -ForegroundColor "Gray" } }
        "success" { if ($OutputLevel -eq "Verbose") { Write-Host $("$ConsoleHeader$Message") -ForegroundColor "Green" } }
        "verbose" { if ($OutputLevel -eq "Verbose") { Write-Host "$ConsoleHeader$Message" } }
        default { if ($OutputLevel -eq "Verbose") { Write-Host "$ConsoleHeader$Message" } }
    }
}

################################################################################
#
#    Load the configration file
#
################################################################################

log verbose "Starting: PSCommandPath=$PSCommandPath ConfigurationFile=$ConfigurationFile CurrentJob=$CurrentJob Location=$Location PSScriptRoot=$PSScriptRoot"

#Check if the configuration file exists
if (Test-Path $ConfigurationFile) {
    #Read the file as xml
    [xml]$Global:Bigipreportconfig = Get-Content $ConfigurationFile

    #Verify that the file was succssfully loaded, otherwise exit
    if ($?) {
        $Outputlevel = $Global:Bigipreportconfig.Settings.Outputlevel
        log success "Successfully loaded config file: $ConfigurationFile"
    } else {
        log error "Can't read config file: $ConfigurationFile from $PSScriptRoot, or config file corrupt. Aborting."
        Exit
    }
} else {
    log error "Failed to load config file $ConfigurationFile from $PSScriptRoot. Aborting."
    Exit
}

Function Get-ScriptVersion {
    if ($env:BIGIPREPORT_VERSION) { return $env:BIGIPREPORT_VERSION }

    $RepoRoot = Split-Path $PSScriptRoot -Parent
    if (-not (Test-Path (Join-Path $RepoRoot ".git"))) { return "dev" }

    if (-not (Get-Command git -ErrorAction SilentlyContinue)) {
        log warning "Running from a git checkout but git is not in PATH, reporting version as dev"
        return "dev"
    }

    $Described = git -C $PSScriptRoot describe --tags --match 'v*' 2>&1
    if ($LASTEXITCODE -ne 0) {
        log warning "git describe failed, reporting version as dev: $Described"
        return "dev"
    }
    return $Described -replace '^v', ''
}

#Script version
$Global:ScriptVersion = Get-ScriptVersion

################################################################################
#
#    Function to send an error report if error reporting is configured
#
################################################################################
Function Send-Errors {
    #Check for errors when executing the script and send them
    If ($Error.Count -gt 0 -or @($Global:LoggedErrors | Where-Object { $_.severity -eq "ERROR" }).Count -gt 0) {
        log verbose "There were errors while generating the report"

        if ($Global:Bigipreportconfig.Settings.ErrorReporting.Enabled -eq $true) {
            $Errorsummary = @"
<html>
    <head>
        <style type="text/css">
            .errortable {
                margin:0px;padding:0px;
                box-shadow: 10px 10px 5px #888888;
                border-collapse: collapse;
                font-family:Ebrima;
            }
            .errortable table{
                border-collapse: collapse;
                border-spacing: 0;
                height:100%;
                margin:0px;
                padding:0px;
                border:1px solid #000000;
            }
            .errortable tr:nth-child(odd){
                background-color:#ffffff;
                border-collapse: collapse;
            }
            .oddrow{
                background-color:#d3e9ff;
            }
            .errortable td{
                vertical-align:middle;
                border:1px solid #000000;
                border-collapse: collapse;
                text-align:left;
                padding:7px;
                font-size:12px;
            }
            .headerrow {
                background-color:#024a91;
                border:0px solid #000000;
                border-collapse: collapse;
                text-align:center;
                font-size:14px;
                font-weight:bold;
                color:#ffffff;
            }
            .error {
                color:red;
            }
        </style>

    </head>
    <body>
"@

            if ($Global:LoggedErrors.Count -gt 0) {
                $Errorsummary += "<h4>The following handled errors was thrown during the execution</h4>"

                Foreach ($HandledError in $Global:LoggedErrors | Where-Object { $_.severity -eq "ERROR" }) {
                    $Errorsummary += "<font class=""error"">" + $HandledError.message + "</font><br>"
                }
            }

            # PowerShell $Error
            if ($Error.Count -gt 0) {
                $Errorsummary += "<h4>The following exceptions were thrown during script execution</h4>"

                $Errorsummary += "<table class=""errortable""><thead><tr class=""headerrow""><th>Category</th><th>Linenumber</th><th>Line</th><th>Stacktrace</th></tr></thead><tbody>"

                Foreach ($ErrorItem in $Error) {
                    if (Get-Member -inputobject $ErrorItem -name "ScriptStackTrace") {
                        $ScriptStackTrace = $ErrorItem.ScriptStackTrace
                        $Category = $ErrorItem.Categoryinfo.Reason
                        $LineNumber = $ErrorItem.InvocationInfo.ScriptLineNumber
                        $PositionMessage = $ErrorItem.InvocationInfo.PositionMessage

                        $Errorsummary += "<tr><td>$Category</td><td>$Linenumber</td><td>$PositionMessage</td><td>$ScriptStackTrace</td></tr>"
                    }
                }

                $Errorsummary += "</tbody></table></body></html>"
            }
            log verbose "Sending report"
            $Subject = "BigIPReport on $($Global:hostname) encountered errors"
            $Body = "$errorsummary"

            Foreach ($Recipient in $Global:Bigipreportconfig.Settings.ErrorReporting.Recipients.Recipient) {
                send-MailMessage -SmtpServer $Global:Bigipreportconfig.Settings.ErrorReporting.SMTPServer -To $Recipient -From $Global:Bigipreportconfig.Settings.ErrorReporting.Sender -Subject $Subject -Body $Body -BodyAsHtml
            }
        } else {
            log warning "No error mail reporting enabled/configured"
        }
    }
}

Function Test-ConfigPath {
    Param($XPath)

    $NodeList = $Global:Bigipreportconfig.SelectNodes($XPath)
    Return $NodeList.Count -gt 0
}

Function Get-F5Credential {
    Param([ValidateSet('Username', 'Password')][string]$Kind)

    $SecretFile = "/run/secrets/f5_$($Kind.ToLower())"
    if (Test-Path -LiteralPath $SecretFile) {
        $Value = (Get-Content -LiteralPath $SecretFile -Raw).Trim()
        if ($Value) { return $Value }
    }

    $EnvName = "F5_$Kind".ToUpper()
    $EnvValue = [Environment]::GetEnvironmentVariable($EnvName)
    if ($EnvValue) { return $EnvValue }

    $ConfigXPath = "/Settings/Credentials/$Kind"
    if (Test-ConfigPath $ConfigXPath) {
        $ConfigValue = $Global:Bigipreportconfig.Settings.Credentials.$Kind
        if ($ConfigValue) { return $ConfigValue }
    }

    throw "$Kind not found. Configure $SecretFile, environment variable $EnvName, or $Kind in the configuration file."
}


################################################################################
#
#    Pre-execution checks
#
################################################################################

#Region pre-execution
$SaneConfig = $true

try {
    $Env:F5_USERNAME = Get-F5Credential -Kind Username
    $Env:F5_PASSWORD = Get-F5Credential -Kind Password
} catch {
    log error $_.Exception.Message
    $SaneConfig = $false
}

if (Test-ConfigPath "Settings/DeviceGroups/DeviceGroup/Device"){
    if (@($Global:Bigipreportconfig.Settings.DeviceGroups.DeviceGroup.Device).Count -eq 0){
        log error "No load balancers configured"
        $SaneConfig = $false
    }
} else {
    log error "Configuration file missing Device entries"
    $SaneConfig = $false
}

if (-not (Test-ConfigPath "/Settings/DeviceGroups/DeviceGroup")) {
    log error "Configuration file missing DeviceGroup entries."
    $SaneConfig = $False
} else {
    Foreach ($DeviceGroup in $Global:Bigipreportconfig.Settings.DeviceGroups.DeviceGroup) {
        If ($null -eq $DeviceGroup.Name -or $DeviceGroup.Name -eq "") {
            log error "A DeviceGroup does not have a name."
            $SaneConfig = $false
        }
        If (@($DeviceGroup.Device | Where-Object { $_ -ne "" } ).Count -eq 0) {
            log error "DeviceGroup `"$($DeviceGroup.Name)`" does not have any devices."
            $SaneConfig = $false
        }
    }
}

if (-not (Test-ConfigPath "/Settings/LogSettings/Enabled")) {
    log error "Configuration file missing or has invalid LogSettings"
    $SaneConfig = $false
} elseif ($Global:Bigipreportconfig.Settings.LogSettings.Enabled -eq "True") {
    if (-not (Test-ConfigPath "/Settings/LogSettings/LogFilePath" -and Test-ConfigPath "/Settings/LogSettings/LogLevel" -and Test-ConfigPath "/Settings/LogSettings/MaximumLines")){
        log error "Logging has been enabled but all logging fields have not been configured"
        $SaneConfig = $false
    }
}

if (Test-ConfigPath "/Settings/MaxJobs"){
    if ($Global:Bigipreportconfig.Settings.MaxJobs -eq "") {
        log error "Configuration file MaxJobs is empty"
        $SaneConfig = $false
    } else {
        $MaxJobs = $Global:Bigipreportconfig.Settings.MaxJobs
    }
} Else {
    log error "Configuration file missing MaxJobs"
    $SaneConfig = $false
}


if (Test-ConfigPath "/Settings/Outputlevel"){
    if($Global:Bigipreportconfig.Settings.Outputlevel -eq ""){
        log error "Configuration file Outputlevel is empty"
        $SaneConfig = $false
    }
} Else {
    log error "Configuration file missing Outputlevel"
    $SaneConfig = $false
}

if ($Global:Bigipreportconfig.Settings.SelectNodes("Shares/Share").Count) {
    Foreach ($Share in $Global:Bigipreportconfig.Settings.Shares.Share) {
        log verbose "Mounting $($Share.Path)"

        & net use $($Share.Path) /user:$($Share.Username) $($Share.Password) | Out-Null

        if ($?) {
            log success "Share $($Share.Path) was mounted successfully"
        } else {
            log error "Share $($Share.Path) could not be mounted"
            $SaneConfig = $false
        }
    }
}

if (-not (Test-ConfigPath "/Settings/iRules/Enabled") -or -not (Test-ConfigPath "/Settings/iRules/ShowiRuleLinks") -or -not (Test-ConfigPath "/Settings/iRules/ShowDataGroupLinks")) {
    log error "Missing options in the global iRules section in the configuration file."
    $SaneConfig = $false
} else {
    if ($Global:Bigipreportconfig.Settings.iRules.Enabled -eq $true -and $Global:Bigipreportconfig.Settings.iRules.ShowiRuleLinks -eq $false -and $Global:Bigipreportconfig.Settings.iRules.ShowDataGroupLinks -eq $true) {
        log error "You can't show data group links without showing irules in the current version."
        $SaneConfig = $false
    }
}

if (-not (Test-ConfigPath "/Settings/RealTimeMemberStates")) {
    log error "Configuration file missing RealTimeMemberStates"
    $SaneConfig = $false
}

if (-not (Test-ConfigPath "/Settings/UseBrotli")) {
    log verbose "Configuration file missing UseBrotli"
    $SaneConfig = $false
    $Global:UseBrotli = $false
} else {
    $Global:UseBrotli = $Global:Bigipreportconfig.Settings.UseBrotli -eq "true"
}

if (-not (Test-ConfigPath "/Settings/SkipCertificateCheck")) {
    log error "Configuration file missing SkipCertificateCheck"
    $SaneConfig = $false
} else {
    $PSDefaultParameterValues.Remove("Invoke-RestMethod:SkipCertificateCheck")
    $PSDefaultParameterValues.Remove("Invoke-WebRequest:SkipCertificateCheck")
    if ($Global:Bigipreportconfig.Settings.SkipCertificateCheck -eq "true") {
        log warning "Insecure SkipCertificateCheck enabled, consider using valid certificates and DNS names"
        $PSDefaultParameterValues.Add("Invoke-RestMethod:SkipCertificateCheck",$true)
        $PSDefaultParameterValues.Add("Invoke-WebRequest:SkipCertificateCheck",$true)
    }
}

if (-not (Test-ConfigPath "/Settings/RestPageSize")) {
    log error "Configuration file missing RestPageSize"
    $SaneConfig = $false
} else {
    $Global:RestPageSize = $Global:Bigipreportconfig.Settings.RestPageSize
}

if (-not (Test-ConfigPath "/Settings/SupportCheck") -or -not (Test-ConfigPath "/Settings/SupportCheck/Enabled") -or -not (Test-ConfigPath "/Settings/SupportCheck/Username") -or -not (Test-ConfigPath "/Settings/SupportCheck/Password") ){
    log error "Configuration file missing SupportCheck options"
    $SaneConfig = $false
} else {
    $SupportCheckOption = $Global:Bigipreportconfig.Settings.SupportCheck
    if($SupportCheckOption.Enabled -eq "True") {
        if ($null -eq $env:F5_SUPPORT_USERNAME -or $null -eq $env:F5_SUPPORT_PASSWORD) {
            if ($null -eq $SupportCheckOption.Username -or $SupportCheckOption.Username -eq "" -or $null -eq $SupportCheckOption.Password -or $SupportCheckOption.Password -eq "") {
                log error "Option SupportCheck has been enabled but the credentials have not been populated."
                log error "Either disable SupportCheck or provide credentials in the config file or via the environment variables F5_SUPPORT_USERNAME/F5_SUPPORT_PASSWORD"
                $SaneConfig = $false
            }
        }
    }
}

if ($env:REPORT_ROOT) {
    $Global:bigipreportconfig.Settings.ReportRoot = $env:REPORT_ROOT
}

if (Test-ConfigPath "/Settings/ReportRoot") {
    # Make sure the report root ends with / or \
    if (-not $Global:bigipreportconfig.Settings.ReportRoot.endswith("/") -and -not $Global:bigipreportconfig.Settings.ReportRoot.endswith("\")) {
        $Global:bigipreportconfig.Settings.ReportRoot += "/"
    }

    if ($Global:bigipreportconfig.Settings.ReportRoot -eq "/"){
        log error "Configuration file has empty ReportRoot"
        $SaneConfig = $false
    } elseif (-not (Test-Path -PathType Container $Global:Bigipreportconfig.Settings.ReportRoot)) {
        log error "Can't access the site root $($Global:Bigipreportconfig.Settings.ReportRoot)"
        $SaneConfig = $false
    }
} else {
    log error "Configuration file missing ReportRoot"
    $SaneConfig = $false
}

if ($null -ne $Env:SLACK_WEBHOOK) {
    $SlackWebhook = $Env:SLACK_WEBHOOK
} elseif (Test-ConfigPath "/Settings/SlackWebhook"){
    $SlackWebHook = $Global:Bigipreportconfig.Settings.SlackWebhook.Trim()
} else {
    log error "Configuration file missing SlackWebhook"
    $SaneConfig = $false
}

if (Test-ConfigPath "/Settings/Alerts/CertificateExpiration"){
    if (Test-ConfigPath "/Settings/Alerts/CertificateExpiration/SlackEnabled"){
        if($Bigipreportconfig.Settings.Alerts.CertificateExpiration.SlackEnabled.Trim() -eq "True" -and $SlackWebHook -eq "") {
            log error "Slack reporting for expired certificates enabled but SlackWebhook has not been defined"
            $SaneConfig = $false
        }
    }
} else {
    log error "Configuration file missing Alerts/CertificateExpiration"
    $SaneConfig = $false
}

if (Test-ConfigPath "/Settings/Alerts/FailedSupportChecks") {
    if (Test-ConfigPath "/Settings/Alerts/FailedSupportChecks/SlackEnabled"){
        if($Bigipreportconfig.Settings.Alerts.FailedSupportChecks.SlackEnabled.Trim() -eq "True" -and $SlackWebHook -eq "") {
            log error "Slack reporting for expired certificates enabled but SlackWebhook has not been defined"
            $SaneConfig = $false
        }
    }
} else {
    log error "Configuration file missing Alerts/FailedSupportChecks"
    $SaneConfig = $false
}

if (Test-ConfigPath "/Settings/Alerts/FailedDevices"){
    if (Test-ConfigPath "/Settings/Alerts/FailedDevices/SlackEnabled"){
        if($Bigipreportconfig.Settings.Alerts.FailedSupportChecks.SlackEnabled.Trim() -eq "True" -and $SlackWebHook -eq "") {
            log error "Slack reporting for failed devices enabled but SlackWebhook has not been defined"
            $SaneConfig = $false
        }
    }
} else {
    log error "Configuration file missing Alerts/FailedDevices"
    $SaneConfig = $false
}

# Load Preferences
$Global:Preferences['HideLoadBalancerFQDN'] = ($Global:Bigipreportconfig.Settings.HideLoadBalancerFQDN -eq $true)
$Global:Preferences['PollingMaxPools'] = [int]$Global:Bigipreportconfig.Settings.RealTimeMemberStates.MaxPools
$Global:Preferences['PollingMaxQueue'] = [int]$Global:Bigipreportconfig.Settings.RealTimeMemberStates.MaxQueue
$Global:Preferences['PollingRefreshRate'] = [int]$Global:Bigipreportconfig.Settings.RealTimeMemberStates.RefreshRate
$Global:Preferences['ShowDataGroupLinks'] = ($Global:Bigipreportconfig.Settings.iRules.ShowDataGroupLinks -eq $true)
$Global:Preferences['ShowiRuleLinks'] = ($Global:Bigipreportconfig.Settings.iRules.ShowiRuleLinks -eq $true)
$Global:Preferences['ShowiRules'] = ($Global:Bigipreportconfig.Settings.iRules.enabled -eq $true)
$Global:Preferences['autoExpandPools'] = ($Global:Bigipreportconfig.Settings.autoExpandPools -eq $true)
$Global:Preferences['regexSearch'] = ($Global:Bigipreportconfig.Settings.regexSearch -eq $true)
$Global:Preferences['showAdcLinks'] = ($Global:Bigipreportconfig.Settings.showAdcLinks -eq $true)
$Global:Preferences['supportCheckEnabled'] = ($Global:Bigipreportconfig.Settings.SupportCheck.Enabled -eq $true)
$Global:Preferences['scriptServer'] = $Global:hostname
$Global:Preferences['scriptVersion'] = $Global:ScriptVersion
$Global:Preferences['startTime'] = $StartTime
$Global:Preferences['NavLinks'] = c@ {}

if ((Get-Member -inputobject $Global:Bigipreportconfig.Settings -name 'NavLinks') -and (Get-Member -inputobject $Global:Bigipreportconfig.Settings.Navlinks -name 'NavLink')) {
    Foreach ($NavLink in $Global:Bigipreportconfig.Settings.NavLinks.NavLink) {
        If ($null -eq $NavLink.Text -or $NavLink.Text -eq "") {
            log error "A NavLink does not have text."
            $SaneConfig = $false
        } elseif ($null -eq $NavLink.URI -or $NavLink.URI -eq "") {
            log error "A NavLink does not have a URI."
            $SaneConfig = $false
        } else {
            $Global:Preferences['NavLinks'][$NavLink.Text] = $NavLink.URI;
        }
    }
}

if (-not $SaneConfig) {
    log verbose "There were errors during the config file sanity check. Please use the included config template to start a new one."

    if ($Global:Bigipreportconfig.Settings.ErrorReporting.Enabled -eq $true) {
        log verbose "Attempting to send an error report via mail"
        Send-Errors
    }

    log verbose "Exiting"
    Exit
} else {
    log success "Pre execution checks were successful"
}
#EndRegion pre-execution

################################################################################
#
#    Variables
#
################################################################################

#Region variables

#Variables used for storing report data
$Global:NATdict = c@ {}
$Global:DeviceGroups = @();

#Build the path to the default document and json files
$Global:paths = c@ {}
$Global:paths.preferences = $Global:bigipreportconfig.Settings.ReportRoot + "json/preferences.json"
$Global:paths.pools = $Global:bigipreportconfig.Settings.ReportRoot + "json/pools.json"
$Global:paths.nodes = $Global:bigipreportconfig.Settings.ReportRoot + "json/nodes.json"
$Global:paths.monitors = $Global:bigipreportconfig.Settings.ReportRoot + "json/monitors.json"
$Global:paths.virtualservers = $Global:bigipreportconfig.Settings.ReportRoot + "json/virtualservers.json"
$Global:paths.irules = $Global:bigipreportconfig.Settings.ReportRoot + "json/irules.json"
$Global:paths.policies = $Global:bigipreportconfig.Settings.ReportRoot + "json/policies.json"
$Global:paths.datagroups = $Global:bigipreportconfig.Settings.ReportRoot + "json/datagroups.json"
$Global:paths.devicegroups = $Global:bigipreportconfig.Settings.ReportRoot + "json/devicegroups.json"
$Global:paths.loadbalancers = $Global:bigipreportconfig.Settings.ReportRoot + "json/loadbalancers.json"
$Global:paths.certificates = $Global:bigipreportconfig.Settings.ReportRoot + "json/certificates.json"
$Global:paths.loggederrors = $Global:bigipreportconfig.Settings.ReportRoot + "json/loggederrors.json"
$Global:paths.asmpolicies = $Global:bigipreportconfig.Settings.ReportRoot + "json/asmpolicies.json"
$Global:paths.nat = $Global:bigipreportconfig.Settings.ReportRoot + "json/nat.json"
$Global:paths.state = $Global:bigipreportconfig.Settings.ReportRoot + "json/state.json"

#Create types used to store the data gathered from the load balancers
Add-Type @'

    using System.Collections;
    public class VirtualServer
    {
        public string name;
        public string description;
        public string ip;
        public string port;
        public string protocol;
        public string profiletype;
        public string defaultpool;
        public string httpprofile;
        public string[] sslprofileclient;
        public string[] sslprofileserver;
        public string[] otherprofiles;
        public string compressionprofile;
        public string[] persistence;
        public string[] irules;
        public string[] policies;
        public string[] pools;
        public string[] vlans;
        public string trafficgroup;
        public string vlanstate;
        public string sourcexlatetype;
        public string sourcexlatepool;
        public string[] asmPolicies;
        public string availability;
        public string enabled;
        public string currentconnections;
        public string maximumconnections;
        public string cpuavg5sec;
        public string cpuavg1min;
        public string cpuavg5min;
        public string loadbalancer;
    }

    public class AddressList {
        public string name;
        public string[] addresses;
        public string loadbalancer;
    }

    public class PortList {
        public string name;
        public string[] ports;
        public string loadbalancer;
    }

    public class TrafficMatching {
        public string name;
        public string destinationaddressinline;
        public string[] destinationaddresslist;
        public string destinationportinline;
        public string[] destinationportlist;
        public string loadbalancer;
    }

    public class Member {
        public string name;
        public string ip;
        public string port;
        public string availability;
        public string enabled;
        public string status;
        public long priority;
        public string currentconnections;
        public string maximumconnections;
    }

    public class Pool {
        public string name;
        public string description;
        public string[] monitors;
        public Member[] members;
        public string loadbalancingmethod;
        public string actiononservicedown;
        public string allownat;
        public string allowsnat;
        public bool orphaned;
        public string loadbalancer;
        public string availability;
        public string enabled;
        public string status;
    }

    public class iRule {
        public string name;
        public string[] pools;
        public string[] nodes;
        public string[] datagroups;
        public string[] virtualservers;
        public string definition;
        public string loadbalancer;
    }

    public class Policy {
        public string name;
        public string[] pools;
        public string[] virtualservers;
        public string definition;
        public string loadbalancer;
    }

    public class Node {
        public string ip;
        public string name;
        public string description;
        public string loadbalancer;
        public bool orphaned;
    }

    public class Monitor {
        public string name;
        public string type;
        public string sendstring;
        public string receivestring;
        public string disablestring;
        public string loadbalancer;
        public string interval;
        public string timeout;
    }

    public class Datagroup {
        public string name;
        public string type;
        public Hashtable data;
        public string[] pools;
        public string loadbalancer;
    }

    public class PoolStatusVip {
        public string url;
        public string working;
        public string state;
    }

    public class DeviceGroup {
        public string name;
        public string[] ips;
    }

    public class Loadbalancer {
        public string name;
        public string ip;
        public string version;
        public string build;
        public string baseBuild;
        public string model;
        public string category;
        public string serial;
        public bool active;
        public bool isonlydevice;
        public string color;
        public string sync;
        public Hashtable modules;
        public PoolStatusVip statusvip;
        public bool success = true;
        public string supportErrorMessage;
    }

    public class ASMPolicy {
        public string name;
        public string learningMode;
        public string enforcementMode;
        public string[] virtualServers;
        public string loadbalancer;
    }

    public class CertificateDetails {
        public string commonName;
        public string countryName;
        public string stateName;
        public string localityName;
        public string organizationName;
        public string divisionName;
    }

    public class Certificate {
        public string fileName;
        public long expirationDate;
        public CertificateDetails subject;
        public string issuer;
        public string subjectAlternativeName;
        public string loadbalancer;
    }

'@

$Global:ModuleToDescription = @{
    "asm"      = "The Application Security Module.";
    "apm"      = "The Access Policy Module.";
    "wam"      = "The Web Accelerator Module.";
    "wom"      = "The WAN Optimization Module.";
    "lc"       = "The Link Controller Module.";
    "ltm"      = "The Local Traffic Manager Module.";
    "gtm"      = "The Global Traffic Manager Module.";
    "unknown"  = "The module is unknown (or unsupported by iControl).";
    "woml"     = "The WAN Optimization Module (Lite).";
    "apml"     = "The Access Policy Module (Lite).";
    "em"       = "The Enterprise Manager Module.";
    "vcmp"     = "The Virtual Clustered MultiProcessing Module.";
    "tmos"     = "The Traffic Management part of the Core OS.";
    "host"     = "The non-Traffic Management = non-GUI part of the Core OS.";
    "ui"       = "The GUI part of the Core OS.";
    "monitors" = "Represents the external monitors - used for stats only.";
    "avr"      = "The Application Visualization and Reporting Module";
    "ilx"      = "iRulesLX"
}
#EndRegion variables

#Make sure that the text is in UTF8
[Console]::OutputEncoding = [System.Text.Encoding]::UTF8

#If configured, read the NAT rules from the specified NAT File

if ($Global:Bigipreportconfig.Settings.NATFilePath -ne "") {
    log verbose "NAT File has been configured"

    if (Test-Path -Path $Global:Bigipreportconfig.Settings.NATFilePath) {
        $NATContent = Get-Content $Global:Bigipreportconfig.Settings.NATFilePath

        $NATContent | ForEach-Object {
            $ArrLine = $_.split("=").Trim()
            if ($ArrLine.Count -eq 2) {
                $Global:NATdict[$arrLine[1]] = $arrLine[0]
            } else {
                log error "Malformed NAT file content detected: Check $_"
            }
        }

        if ($NATdict.count -gt 0) {
            log success "Loaded $($NATdict.count) NAT entries"
        } else {
            log error "No NAT entries loaded"
        }
    } else {
        log error "NAT file not found in $($Global:Bigipreportconfig.Settings.NATFilePath)"
    }
}

Function Convert-MaskToCIDR([string] $dottedMask)
{
    $result = 0;
    # ensure we have a valid IPv4 address (broken for IPv6)
    [IPAddress] $ip = $dottedMask;
    $octets = $ip.IPAddressToString.Split('.');
    foreach($octet in $octets)
    {
        while(0 -ne $octet)
        {
            $octet = ($octet -shl 1) -band [byte]::MaxValue
            $result++;
        }
    }
    return $result;
}

#Region Get-LTMInformation

#Function used to gather data from the load balancers
function Get-LTMInformation {
    Param(
        $Headers,
        $LoadBalancerObjects,
        $Session
    )

    log verbose "Caching LTM information"

    #Set some variables to make the code nicer to read
    $LoadBalancerName = $LoadBalancerObjects.LoadBalancer.name
    $LoadBalancerIP = $LoadBalancerObjects.LoadBalancer.ip

    $MajorVersion = $LoadBalancerObjects.LoadBalancer.version.Split(".")[0]
    #$Minorversion = $LoadBalancerObjects.LoadBalancer.version.Split(".")[1]

    #Region ASM Policies

    $LoadBalancerObjects.ASMPolicies = c@ {}

    #Check if ASM is enabled
    if ($LoadBalancerObjects.LoadBalancer.modules["asm"]) {

        log verbose "Getting ASM Policy information"
        try {
            $Response = Invoke-RestMethod -WebSession $Session -Uri "https://$LoadBalancerIP/mgmt/tm/asm/policies"
        } Catch {
            $Line = $_.InvocationInfo.ScriptLineNumber
            log error "Unable to load ASM policies. (line $Line)"
        }

        Foreach ($Policy in $Response.items) {
            $ObjTempPolicy = New-Object -Type ASMPolicy

            $ObjTempPolicy.name = $Policy.fullPath
            if (Get-Member -inputobject $Policy -name 'enforcementMode') {
                $ObjTempPolicy.enforcementMode = $Policy.enforcementMode
            }
            if (Get-Member -inputobject $Policy -name 'learningMode') {
                $ObjTempPolicy.learningMode = $Policy.learningMode
            }
            if (Get-Member -inputobject $Policy -name 'virtualServers') {
                $ObjTempPolicy.virtualServers = $Policy.virtualServers
            }
            $ObjTempPolicy.loadbalancer = $LoadBalancerName

            $LoadBalancerObjects.ASMPolicies.add($ObjTempPolicy.name, $ObjTempPolicy)
        }
    }

    #EndRegion

    #Region Cache Address Lists

    log verbose "Caching address lists"
    $Response = ""
    try {
        $Response = Invoke-RestMethod -WebSession $Session -Uri "https://$LoadBalancerIP/mgmt/tm/net/address-list"
    } catch {
        $Line = $_.InvocationInfo.ScriptLineNumber
        log error "Error loading address list . $_ (line $Line)"
    }

    $LoadBalancerObjects.AddressLists = c@ {}

    if (Get-Member -InputObject $Response -Name 'items') {
        Foreach ($AddressList in $Response.items) {
            $ObjAddressList = New-Object -TypeName "AddressList"
            $ObjAddressList.name = $AddressList.fullPath
            $ObjAddressList.addresses = $AddressList.addresses.name
            $ObjAddressList.loadbalancer = $LoadBalancerName
            $LoadBalancerObjects.AddressLists.add($ObjAddressList.name, $ObjAddressList)
        }
    }

    #EndRegion

    #Region Cache Port Lists

    log verbose "Caching port lists"
    $Response = ""
    try {
        $Response = Invoke-RestMethod -WebSession $Session -Uri "https://$LoadBalancerIP/mgmt/tm/net/port-list"
    } catch {
        $Line = $_.InvocationInfo.ScriptLineNumber
        log error "Error loading port lists . $_ (line $Line)"
    }

    $LoadBalancerObjects.PortLists = c@ {}

    if (Get-Member -InputObject $Response -Name 'items') {
        Foreach ($PortList in $Response.items) {
            $ObjPortList = New-Object -TypeName "PortList"
            $ObjPortList.name = $PortList.fullPath
            $ObjPortList.ports = $PortList.ports.name
            $ObjPortList.loadbalancer = $LoadBalancerName
            $LoadBalancerObjects.PortLists.add($ObjPortList.name, $ObjPortList)
        }
    }

    #EndRegion

    #Region Cache Traffic matching

    log verbose "Caching traffic matching"
    $Response = ""
    try {
        $Response = Invoke-RestMethod -WebSession $Session -Uri "https://$LoadBalancerIP/mgmt/tm/ltm/traffic-matching-criteria"
    } catch {
        $Line = $_.InvocationInfo.ScriptLineNumber
        log error "Error loading traffic matchings. $_ (line $Line)"
    }

    $LoadBalancerObjects.TrafficMatchings = c@ {}

    if( Get-Member -InputObject $Response -Name 'items' ){
        Foreach ($TrafficMatching in $Response.items) {
            $ObjTrafficMatching = New-Object -TypeName "TrafficMatching"
            $ObjTrafficMatching.name = $TrafficMatching.fullPath
            if (Get-Member -inputobject $TrafficMatching -name "destinationAddressList") {
                $ObjTrafficMatching.destinationaddresslist = $LoadBalancerObjects.AddressLists[$TrafficMatching.destinationaddresslist].addresses
            }
            if (Get-Member -inputobject $TrafficMatching -name "destinationAddressInline") {
                $ObjTrafficMatching.destinationaddressinline = $TrafficMatching.destinationAddressInline
            }
            if (Get-Member -inputobject $TrafficMatching -name "destinationPortList") {
                $ObjTrafficMatching.destinationportlist = $LoadBalancerObjects.PortLists[$TrafficMatching.destinationportlist].ports
            }
            if (Get-Member -inputobject $TrafficMatching -name "destinationPortInline") {
                $ObjTrafficMatching.destinationportinline = $TrafficMatching.destinationPortInline
            }

            $ObjTrafficMatching.loadbalancer = $LoadBalancerName
            $LoadBalancerObjects.TrafficMatchings.add($ObjTrafficMatching.name, $ObjTrafficMatching)
        }
    }

    #EndRegion

    #Region Cache certificate information

    log verbose "Caching certificates"

    $LoadBalancerObjects.Certificates = c@ {}

    $Response = ""
    try {
        $Response = Invoke-RestMethod -WebSession $Session -Uri "https://$LoadBalancerIP/mgmt/tm/sys/crypto/cert"
    } catch {
        $Line = $_.InvocationInfo.ScriptLineNumber
        log error "Error loading certificates. $_ (line $Line)"
    }

    $unixEpochStart = new-object DateTime 1970, 1, 1, 0, 0, 0, ([DateTimeKind]::Utc)

    if (Get-Member -InputObject $Response -Name 'items') {
        Foreach ($Certificate in $Response.items) {
            $ObjSubject = New-Object -TypeName "CertificateDetails"

            if (Get-Member -inputobject $Certificate -name "commonName") {
                $ObjSubject.commonName = $Certificate.commonName
            }
            if (Get-Member -inputobject $Certificate -name "country") {
                $ObjSubject.countryName = $Certificate.country
            }
            if (Get-Member -inputobject $Certificate -name "state") {
                $ObjSubject.stateName = $Certificate.state
            }
            if (Get-Member -inputobject $Certificate -name "city") {
                $ObjSubject.localityName = $Certificate.city
            }
            if (Get-Member -inputobject $Certificate -name "ou") {
                $ObjSubject.organizationName = $Certificate.organization
            }
            if (Get-Member -inputobject $Certificate -name "ou") {
                $ObjSubject.divisionName = $Certificate.ou
            }

            $ObjCertificate = New-Object -TypeName "Certificate"

            $ObjCertificate.fileName = $Certificate.fullPath
            $expiration = [datetime]::ParseExact($Certificate.apiRawValues.expiration.Replace(' GMT', '').Replace("  ", " "), "MMM d H:mm:ss yyyy", [CultureInfo]::InvariantCulture)
            $ObjCertificate.expirationDate = ($expiration - $unixEpochStart).TotalSeconds
            $ObjCertificate.subject = $ObjSubject
            if (Get-Member -inputobject $Certificate -name "subjectAlternativeName") {
                $ObjCertificate.subjectAlternativeName = $Certificate.subjectAlternativeName.replace('DNS:', '')
            } else {
                $ObjCertificate.subjectAlternativeName = ""
            }
            if (Get-Member -inputobject $Certificate.apiRawValues -name "issuer") {
                $ObjCertificate.issuer = $Certificate.apiRawValues.issuer -replace '.*CN=(.*?),.*','$1'
            } else {
                $ObjCertificate.issuer = ""
            }
            $ObjCertificate.loadbalancer = $LoadBalancerName

            $LoadBalancerObjects.Certificates.add($ObjCertificate.fileName, $ObjCertificate)
        }
    }

    #EndRegion

    #Region Cache node data

    $LoadBalancerObjects.Nodes = c@ {}

    log verbose "Caching nodes"

    $Response = Invoke-RestMethod -WebSession $Session -Uri "https://$LoadBalancerIP/mgmt/tm/ltm/node"
    $Nodes = $Response.items

    Foreach ($Node in $Nodes) {
        $ObjTempNode = New-Object Node

        $ObjTempNode.ip = $Node.address
        $ObjTempNode.name = $Node.fullPath
        if (Get-Member -inputobject $Node -name "description") {
            $ObjTempNode.description = [Regex]::Unescape($Node.description)
        } else {
            $ObjTempNode.description = ""
        }
        $ObjTempNode.loadbalancer = $LoadBalancerName

        if ($ObjTempNode.name -eq "") {
            $ObjTempNode.name = "Unnamed"
        }

        $LoadBalancerObjects.Nodes.add($ObjTempNode.name, $ObjTempNode)
    }

    #EndRegion

    #Region Caching monitor data

    $LoadBalancerObjects.Monitors = c@ {}

    log verbose "Caching monitors"

    $Monitors = $()
    Foreach ($MonitorType in ("http", "https", "icmp", "gateway-icmp", "real-server", "snmp-dca", "tcp-half-open", "tcp", "udp")) {
        $Response = Invoke-RestMethod -WebSession $Session -Uri "https://$LoadBalancerIP/mgmt/tm/ltm/monitor/$MonitorType"
        [array]$Monitors += $Response.items
    }

    Foreach ($Monitor in $Monitors) {
        $ObjTempMonitor = New-Object Monitor

        $ObjTempMonitor.loadbalancer = $LoadBalancerName

        $ObjTempMonitor.name = $Monitor.fullPath
        $ObjTempMonitor.interval = $Monitor.interval
        $ObjTempMonitor.timeout = $Monitor.timeout
        $ObjTempMonitor.type = $Monitor.kind.Replace("tm:ltm:monitor:", "")

        if (Get-Member -inputobject $Monitor -name "send") {
            $ObjTempMonitor.sendstring = $Monitor.send
        } else {
            $ObjTempMonitor.sendstring = ""
        }
        if (Get-Member -inputobject $Monitor -name "recv") {
            $ObjTempMonitor.receivestring = $Monitor.recv
        } else {
            $ObjTempMonitor.receivestring = ""
        }

        if (Get-Member -inputobject $Monitor -name "recvDisable") {
            $ObjTempMonitor.disablestring = $Monitor.recvDisable
        } else {
            $ObjTempMonitor.disablestring = ""
        }

        $LoadBalancerObjects.Monitors.add($ObjTempMonitor.name, $ObjTempMonitor)
    }

    #EndRegion

    #Region Caching Pool information

    log verbose "Caching Pools"

    $LoadBalancerObjects.Pools = c@ {}

    [array]$Pools = @()
    $skip=0
    Do {
        $Response = Invoke-RestMethod -WebSession $Session -Uri "https://$LoadBalancerIP/mgmt/tm/ltm/pool?expandSubcollections=true&`$top=$Global:RestPageSize&`$skip=$skip"
        [array]$Pools += $Response.items
        $skip += $Global:RestPageSize
    } Until ($Response.totalItems -eq $Response.startIndex - 1 + $Response.currentItemCount)

    $PoolStatsDict = c@ {}
    If ($MajorVersion -ge 12) {
        # Need 12+ to support members/stats
        $Response = Invoke-WebRequest -WebSession $Session -Uri "https://$LoadBalancerIP/mgmt/tm/ltm/pool/members/stats" |
                ConvertFrom-Json -AsHashtable
        Foreach ($PoolStat in $Response.entries.Values) {
            $PoolStatsDict.add($PoolStat.nestedStats.entries.tmName.description, $PoolStat.nestedStats.entries)
        }
    }

    Foreach ($Pool in $Pools) {
        $ObjTempPool = New-Object -Type Pool
        $ObjTempPool.loadbalancer = $LoadBalancerName
        $ObjTempPool.name = $Pool.fullPath
        if (Get-Member -inputobject $Pool -name 'monitor') {
            # Split into words and take any that start with /
            # Could be at least "<monitor> and <monitor>" or "min 1 of { <monitor> <monitor> }"
            $objTempPool.monitors = [array]$Pool.monitor.split(' ') -match '\/[^ ]*'
        }
        $ObjTempPool.loadbalancingmethod = $Pool.loadBalancingMode
        $ObjTempPool.actiononservicedown = $Pool.serviceDownAction
        $ObjTempPool.allownat = $Pool.allowNat
        $ObjTempPool.allowsnat = $Pool.allowSnat
        if (Get-Member -inputobject $Pool -name 'description') {
            $ObjTempPool.description = [Regex]::Unescape($Pool.description)
        } else {
            $ObjTempPool.description = ""
        }
        if (!$PoolStatsDict[$Pool.fullPath]) {
            log verbose ("Polling stats for " + $Pool.fullPath)
            # < v12 does not support member/stats, poll stats for each pool
            $uri = "https://$LoadBalancerIP/mgmt/tm/ltm/pool/" + $Pool.fullPath.replace("/", "~") + "/stats?`$filter=partition%20eq%20" + $Pool.fullPath.Split("/")[1]
            $Response = Invoke-WebRequest -WebSession $Session -Uri $uri | ConvertFrom-Json -AsHashtable
            try {
                $PoolStatsDict.add($Pool.fullPath, $Response.entries.Values.nestedStats.entries)
            } catch {
                $PoolStatsDict.add($Pool.fullPath, $Response.entries)
            }
        }
        $ObjTempPool.availability = $PoolStatsDict[$Pool.fullPath].'status.availabilityState'.description
        $ObjTempPool.enabled = $PoolStatsDict[$Pool.fullPath].'status.enabledState'.description
        $ObjTempPool.status = $PoolStatsDict[$Pool.fullPath].'status.statusReason'.description

        if ($Pool.membersReference.Count -gt 0) {
            $MemberStatsDict = c@ {}
            $search = 'https://localhost/mgmt/tm/ltm/pool/members/' + $Pool.fullPath.replace("/", "~") + '/members/stats'
            try {
                $MemberStats = $PoolStatsDict[$Pool.fullPath].$search.nestedStats.entries
            } catch {
                $uri = "https://$LoadBalancerIP/mgmt/tm/ltm/pool/" + $Pool.fullPath.replace("/", "~") + "/members/stats"
                $Response = Invoke-WebRequest -WebSession $Session -Uri $uri | ConvertFrom-Json -AsHashtable
                try {
                    $MemberStats = $Response.entries
                } catch {
                    $MemberStats = c@ {}
                }
            }
            Foreach ($MemberStat in $MemberStats.Values) {
                if ($MemberStat.nestedStats.entries.nodeName.description.contains(':')) {
                    # IPv6 has dot separator for port
                    $MemberStatsDict.add($MemberStat.nestedStats.entries.nodeName.description + '.' + $MemberStat.nestedStats.entries.port.value, $MemberStat.nestedStats.entries)
                } else {
                    # IPv4 has colon separator for port
                    $MemberStatsDict.add($MemberStat.nestedStats.entries.nodeName.description + ':' + $MemberStat.nestedStats.entries.port.value, $MemberStat.nestedStats.entries)
                }
            }
            try {
                Foreach ($PoolMember in $Pool.membersReference.items) {
                    #Create a new temporary object of the member class
                    $ObjTempMember = New-Object Member
                    $ObjTempMember.Name = $PoolMember.fullPath
                    $ObjTempMember.ip = $PoolMember.address
                    if ($PoolMember.name -match ':.*\.') {
                        $ObjTempMember.Port = $PoolMember.name.split('.')[1]
                    } else {
                        $ObjTempMember.Port = $PoolMember.name.split(':')[1]
                    }
                    $ObjTempMember.Priority = $PoolMember.priorityGroup
                    $ObjTempMember.Status = $PoolMember.state

                    try {
                        $ObjTempMember.Availability = $MemberStatsDict[$PoolMember.fullPath].'status.availabilityState'.description
                    } catch {
                        $ObjTempMember.Availability = ""
                    }
                    $ObjTempMember.Enabled = $MemberStatsDict[$PoolMember.fullPath].'status.enabledState'.description
                    $ObjTempMember.currentconnections = $MemberStatsDict[$PoolMember.fullPath].'serverside.curConns'.value
                    $ObjTempMember.maximumconnections = $MemberStatsDict[$PoolMember.fullPath].'serverside.maxConns'.value

                    $ObjTempPool.members += $ObjTempMember
                }
            } catch {}
        }
        $LoadBalancerObjects.Pools.add($ObjTempPool.name, $ObjTempPool)
    }

    #EndRegion

    #Region Caching Policy information

    log verbose "Caching Policies"

    $LoadBalancerObjects.Policies = c@ {}

    $Response = Invoke-RestMethod -WebSession $Session -Uri "https://$LoadBalancerIP/mgmt/tm/ltm/policy?expandSubcollections=true"
    [array]$Policies = $Response.items

    Foreach ($Policy in $Policies) {
        $ObjF5Policy = New-Object -Type Policy
        $ObjF5Policy.loadbalancer = $LoadBalancerName
        $ObjF5Policy.name = $Policy.fullPath
        $ObjF5Policy.pools = @()

        $exactStrategy = $Policy.strategy -replace "/Common/",""

        $ObjF5Policy.definition = "{"
        $ObjF5Policy.definition += "`n    Name: " + $Policy.name
        $ObjF5Policy.definition += "`n    Strategy: " + $exactStrategy
        if (Get-Member -inputobject $Policy.rulesReference -name 'items') {
            $TempCount = 0
            ForEach ($ruleSet in $Policy.rulesReference.items) {
                $TempCount += 1
                $ObjF5Policy.definition += "`n    Rule No." + $TempCount + ": " + $ruleSet.fullPath
                try {
                    $ObjF5Policy.definition += "`n        Match all of the following conditions:"
                    ForEach ($condition in $ruleSet.conditionsReference.items) {
                        if($condition.tcp -eq "True" -And $condition.port -eq "True" -And $condition.request -eq "True"){
                            $ObjF5Policy.definition += "`n        -TCP port is '" + $condition.values + "' at request time.`n"
                        } else {
                            $ObjF5Policy.definition += "`n        -Under Construction...`n        " #+ $condition + "`n" #please update the if statements to handle this policy
                        }
                    }
                } catch {
                    $ObjF5Policy.definition += "`n        -All traffic.`n"
                }
                $ObjF5Policy.definition += "`n        Do the following when traffic matches:"
                ForEach ($action in $ruleSet.actionsReference.items) {

                    # Collect pool dependencies independently of ASM actions.
                    if ($action.pool) {
                        $PoolName = [string]$action.pool

                        if (-not $PoolName.StartsWith("/")) {
                            $PolicyFolder = $Policy.fullPath.Substring(
                                0, $Policy.fullPath.LastIndexOf("/")
                            )
                            $Candidates = @(
                                "$PolicyFolder/$PoolName"
                                "/Common/$PoolName"
                            )
                        } else {
                            $Candidates = @($PoolName)
                        }

                        $MatchedPool = $Candidates |
                            Where-Object {
                                $LoadBalancerObjects.Pools.ContainsKey($_)
                            } |
                            Select-Object -First 1

                        if ($MatchedPool) {
                            $ObjF5Policy.pools += $MatchedPool
                        } else {
                            log info "Unresolved policy pool $PoolName in $($Policy.fullPath) on $LoadBalancerName"
                        }
                    }

                    if (Get-Member -inputobject $action -name 'asm') {
                        if ($action.asm -eq "true" -And ( Get-Member -inputobject $action -name 'enable' ) -And $action.enable -eq "true" -And $action.request -eq "true") {
                            $ObjF5Policy.definition += "`n        -Enable asm for policy '" + $action.policy + "' at request time."
                        }
                        if ($action.asm -eq "true" -And ( Get-Member -inputobject $action -name 'disable' ) -And $action.disable -eq "true" -And $action.request -eq "true") {
                            $ObjF5Policy.definition += "`n        -Disable asm at request time."
                        }
                        if ( ( Get-Member -inputobject $action -name 'replace' ) -And $action.replace -eq "true" -And $action.httpHeader -eq "true" -And $action.request -eq "true") {
                            $ObjF5Policy.definition += "`n        -Replace HTTP Header named '" + $action.tmName + "' with value '" + $action.value + "' at request time."
                        }
                        if ( ( Get-Member -inputobject $action -name 'redirect' ) -And $action.redirect -eq "true" -And $action.httpReply -eq "true" -And $action.request -eq "true") {
                            $ObjF5Policy.definition += "`n        -Redirect to location '" + $action.location + "' at request time."
                        }
                        if ( ( Get-Member -inputobject $action -name 'forward' ) -And $action.forward -eq "true" -And $action.select -eq "true" -And $action.request -eq "true") {
                            # maybe check if pool exists as well
                            $ObjF5Policy.definition += "`n        -Forward traffic to pool '" + $action.pool + "' at request time."
                        } else {
                            $ObjF5Policy.definition += "`n        -Under Construction...`n        " + $action + "`n" #please update the if statements to handle this policy
                        }
                    }
                }
            }
        }
        $ObjF5Policy.definition += "`n}"

        $ObjF5Policy.pools = @(
            $ObjF5Policy.pools | Sort-Object -Unique
        )

        $ObjF5Policy.virtualServers = @()

        $LoadBalancerObjects.Policies.add($ObjF5Policy.name, $ObjF5Policy)
    }

    #EndRegion

    #Region Cache DataGroups

    log verbose "Caching datagroups"

    $LoadBalancerObjects.DataGroups = c@ {}
    $Pools = $LoadBalancerObjects.Pools.Keys | Sort-Object -Unique

    $Response = Invoke-RestMethod -WebSession $Session -Uri "https://$LoadBalancerIP/mgmt/tm/ltm/data-group/internal"
    $DataGroups = $Response.items

    Foreach ($DataGroup in $DataGroups) {

        $ObjTempDataGroup = New-Object -Type DataGroup
        $ObjTempDataGroup.name = $DataGroup.fullPath
        $ObjTempDataGroup.type = $DataGroup.type
        $ObjTempDataGroup.loadbalancer = $LoadBalancerName
        $Partition = $DataGroup.partition

        $Dgdata = New-Object System.Collections.Hashtable
        $TempPools = @()

        if (Get-Member -inputobject $DataGroup -name 'records') {
            Foreach ($Record in $DataGroup.records) {
                if (Get-Member -inputobject $Record -name 'data') {
                    $DgData.Add($Record.name, $Record.data)
                } else {
                    $DgData.Add($Record.name, "")
                    continue
                }

                Foreach ($term in $record.data.Split(" ")) {
                    # if data contains pool names, add to .pools and change type to Pools
                    if (!$term.contains("=")) {
                        if ($term.contains("/")) {
                            $TempPool = $term
                        } else {
                            $TempPool = "/$Partition/" + $term
                        }

                        if ($Pools -contains $TempPool) {
                            $TempPools += $TempPool
                        }
                    }
                }
            }
        }

        $ObjTempDataGroup.data = $Dgdata

        if ($TempPools.Count -gt 0) {
            $ObjTempDataGroup.pools = @($TempPools | Sort-Object -Unique)
            $ObjTempDataGroup.type = "Pools"
        } else {
            $ObjTempDataGroup.pools = @()
        }

        $LoadBalancerObjects.DataGroups.add($ObjTempDataGroup.name, $ObjTempDataGroup)
    }

    $Response = Invoke-RestMethod -WebSession $Session -Uri "https://$LoadBalancerIP/mgmt/tm/ltm/data-group/external"

    if (Get-Member -inputobject $Response -name 'items') {
        Foreach ($DataGroup in $Response.items) {

            $ObjTempDataGroup = New-Object -Type DataGroup
            $ObjTempDataGroup.name = $DataGroup.fullPath
            $ObjTempDataGroup.type = $DataGroup.type
            $ObjTempDataGroup.loadbalancer = $LoadBalancerName

            $LoadBalancerObjects.DataGroups.add($ObjTempDataGroup.name, $ObjTempDataGroup)
        }
    }

    #EndRegion

    #Region Cache iRules

    log verbose "Caching iRules"

    $DataGroups = $LoadBalancerObjects.DataGroups.Keys | Sort-Object -Unique

    $LoadBalancerObjects.iRules = c@ {}

    $Response = Invoke-RestMethod -WebSession $Session -Uri "https://$LoadBalancerIP/mgmt/tm/ltm/rule"
    $iRules = $Response.items

    $LastPartition = ''

    Foreach ($iRule in $iRules) {
        $ObjiRule = New-Object iRule

        $ObjiRule.name = $iRule.fullPath
        if (Get-Member -inputobject $iRule -name "apiAnonymous") {
            $ObjiRule.definition = $iRule.apiAnonymous
        } else {
            $ObjiRule.definition = ""
        }
        $ObjiRule.loadbalancer = $LoadBalancerName

        $Partition = $iRule.partition

        if ($Partition -ne $LastPartition) {
            $SearchPools = $Pools -replace "/$Partition/", ""
            $SearchDataGroups = $DataGroups -replace "/$Partition/", ""
            $SearchNodes = $Nodes | ForEach-Object { $_.address }
        }

        $LastPartition = $Partition

        $MatchedPools = @($SearchPools | Where-Object { $ObjiRule.definition -match '(?<![\w-])' + [regex]::Escape($_) + '(?![\w-])' } | Sort-Object -Unique)
        $MatchedPools = $MatchedPools -replace "^([^/])", "/$Partition/`$1"
        $ObjiRule.pools = $MatchedPools

        $MatchedNodes = @($SearchNodes | Where-Object { $ObjiRule.definition -match '(?<![\w-])' + [regex]::Escape($_) + '(?![\w-])' } | Sort-Object -Unique)
        $MatchedNodes = $MatchedNodes -replace "^([^/])", "/$Partition/`$1"
        $ObjiRule.nodes = $MatchedNodes

        $MatchedDataGroups = @($SearchDataGroups | Where-Object { $ObjiRule.definition -match '(?<![\w-])' + [regex]::Escape($_) + '(?![\w-])' } | Sort-Object -Unique)
        $MatchedDataGroups = $MatchedDataGroups -replace "^([^/])", "/$Partition/`$1"
        $ObjiRule.datagroups = $MatchedDataGroups

        $ObjiRule.virtualservers = @()

        $LoadBalancerObjects.iRules.add($ObjiRule.name, $ObjiRule)
    }

    #EndRegion

    #Region Cache profiles

    log verbose "Caching profiles"

    $ProfileLinks = Invoke-RestMethod -WebSession $Session -Uri "https://$LoadBalancerIP/mgmt/tm/ltm/profile"

    $ProfileDict = c@ {}

    Foreach ($ProfileLink in $ProfileLinks.items.reference.link) {
        $ProfileType = $ProfileLink.split("/")[7].split("?")[0]
        $Response = Invoke-RestMethod -WebSession $Session -Uri "https://$LoadBalancerIP/mgmt/tm/ltm/profile/${ProfileType}"
        if (Get-Member -inputobject $Response -name 'items') {
            Foreach ($Profile in $Response.items) {
                $ProfileDict.add($Profile.fullPath, $Profile)
            }
        }
    }

    #EndRegion

    #Region Cache virtual address information

    $Response = Invoke-RestMethod -WebSession $Session -Uri "https://$LoadBalancerIP/mgmt/tm/ltm/virtual-address"
    $VirtualAddresses = $Response.items

    $TrafficGroupDict = c@ {}

    Foreach ($VirtualAddress in $VirtualAddresses) {
        $TrafficGroupDict.add($VirtualAddress.fullPath, $VirtualAddress.trafficGroup)
    }

    #EndRegion

    #Region Cache traffic group ownership information

    $TrafficGroupOwnerDict = @{}
    $AmbiguousTrafficGroups = @{}

    try {
        $Response = Invoke-RestMethod -WebSession $Session -Uri "https://$LoadBalancerIP/mgmt/tm/cm/traffic-group/stats"

        foreach ($TrafficGroupProperty in $Response.entries.PSObject.Properties) {
            $TrafficGroupStat = $TrafficGroupProperty.Value
            $StatsEntries = $TrafficGroupStat.nestedStats.entries

            if ($StatsEntries.failoverState.description -eq "active") {
                $TrafficGroup = $StatsEntries.trafficGroup.description
                $DeviceName = ($StatsEntries.deviceName.description -split '/')[-1]

                if ($TrafficGroup -and $DeviceName) {
                    if ($AmbiguousTrafficGroups.ContainsKey($TrafficGroup)) {
                        continue
                    }

                    if ($TrafficGroupOwnerDict.ContainsKey($TrafficGroup) -and
                        $TrafficGroupOwnerDict[$TrafficGroup] -ne $DeviceName) {
                        $TrafficGroupOwnerDict.Remove($TrafficGroup)
                        $AmbiguousTrafficGroups[$TrafficGroup] = $true
                        log info "Conflicting active owners for traffic group $TrafficGroup; retaining virtual servers"
                        continue
                    }

                    $TrafficGroupOwnerDict[$TrafficGroup] = $DeviceName
                }
            }
        }

        $LoadBalancerObjects.TrafficGroupOwners = $TrafficGroupOwnerDict

        # Collect actual Sync-Failover membership for duplicate suppression.
        $LoadBalancerObjects.SyncFailoverGroup = $null
        $LoadBalancerObjects.SyncFailoverMembers = @()

        try {
            $HAResponse = Invoke-RestMethod `
                -WebSession $Session `
                -Uri "https://$LoadBalancerIP/mgmt/tm/cm/device-group?expandSubcollections=true"

            $HAGroups = @(
                $HAResponse.items | Where-Object {
                    $_.type -eq "sync-failover" -and
                    $_.devicesReference.items.name -contains $LoadBalancerName
                }
            )

            if ($HAGroups.Count -eq 1) {
                $HAGroup = $HAGroups[0]

                $Members = @(
                    $HAGroup.devicesReference.items.name |
                        Where-Object { $_ } |
                        Sort-Object -Unique
                )

                if ($HAGroup.fullPath -and $Members.Count -gt 1) {
                    $LoadBalancerObjects.SyncFailoverGroup = $HAGroup.fullPath
                    $LoadBalancerObjects.SyncFailoverMembers = $Members

                    log info "Verified Sync-Failover group $($HAGroup.fullPath): $($Members -join ', ')"
                }
            }

            if (-not $LoadBalancerObjects.SyncFailoverGroup) {
                log verbose "No unambiguous Sync-Failover membership found"
            }

        } catch {
            log info "Unable to retrieve Sync-Failover membership: $($_.Exception.Message)"
        }

        log verbose "Retrieved ownership for $($TrafficGroupOwnerDict.Count) active traffic groups"

        # Retrieve configured traffic-group unit IDs using the existing session.
        $TrafficGroupUnitIdDict = @{}

        try {
            $TrafficGroupConfig = Invoke-RestMethod `
                -WebSession $Session `
                -Uri "https://$LoadBalancerIP/mgmt/tm/cm/traffic-group"

            foreach ($TrafficGroup in $TrafficGroupConfig.items) {
                if ($TrafficGroup.fullPath -and $null -ne $TrafficGroup.unitId) {
                    $TrafficGroupUnitIdDict[$TrafficGroup.fullPath] = [int]$TrafficGroup.unitId
                }
            }

            $LoadBalancerObjects.TrafficGroupUnitIds = $TrafficGroupUnitIdDict

            log verbose "Retrieved unit IDs for $($TrafficGroupUnitIdDict.Count) traffic groups"
        } catch {
            $Line = $_.InvocationInfo.ScriptLineNumber
            log info "Unable to retrieve traffic-group unit IDs; unattached-object deduplication will be skipped. (line $Line)"
        }
    } catch {
        $Line = $_.InvocationInfo.ScriptLineNumber
        log info "Unable to retrieve traffic group ownership; retaining existing virtual server collection. (line $Line)"
    }

    #EndRegion

    #Region Cache Virtual Server information

    log verbose "Caching Virtual servers"

    $LoadBalancerObjects.VirtualServers = c@ {}

    $Response = ""
    try {

        $skip=0
        [array]$VirtualServers = @()
        Do {
            $Response = Invoke-RestMethod -WebSession $Session -Uri "https://$LoadBalancerIP/mgmt/tm/ltm/virtual?expandSubcollections=true&`$top=$Global:RestPageSize&`$skip=$skip"
            [array]$VirtualServers += $Response.items
            $skip += $Global:RestPageSize
        } Until ($Response.totalItems -eq $Response.startIndex - 1 + $Response.currentItemCount)

        $VirtualStatsDict = c@ {}
        $Response = Invoke-WebRequest -WebSession $Session -Uri "https://$LoadBalancerIP/mgmt/tm/ltm/virtual/stats" |
                ConvertFrom-Json -AsHashtable
        Foreach ($VirtualStat in $Response.entries.Values) {
            $VirtualStatsDict.add($VirtualStat.nestedStats.entries.tmName.description, $VirtualStat.nestedStats.entries)
        }

        Foreach ($VirtualServer in $VirtualServers) {
            $ObjTempVirtualServer = New-Object VirtualServer

            $ObjTempVirtualServer.loadbalancer = $LoadBalancerName
            $ObjTempVirtualServer.name = $VirtualServer.fullPath
            if (Get-Member -inputobject $VirtualServer -name 'description') {
                $ObjTempVirtualServer.description = [Regex]::Unescape($VirtualServer.description)
            } else {
                $ObjTempVirtualServer.description = ""
            }
            # remove partition name if present (internal vs do not have a partition)
            $destination = $VirtualServer.destination -replace ".*/", ""
            if ($destination -match ':.*\.') {
                # parse ipv6 addresses deaf:beef::1.port
                $ObjTempVirtualServer.ip = $destination.split('.')[0]
                $ObjTempVirtualServer.trafficgroup = $TrafficGroupDict["/" + $VirtualServer.partition + "/" + $ObjTempVirtualServer.ip]
                $ObjTempVirtualServer.port = $destination.split('.')[1]
            } else {
                # parse ipv4 addresses 10.0.0.1:port
                $ObjTempVirtualServer.ip = $destination.split(':')[0]
                $ObjTempVirtualServer.trafficgroup = $TrafficGroupDict["/" + $VirtualServer.partition + "/" + $ObjTempVirtualServer.ip]
                $ObjTempVirtualServer.port = $destination.split(':')[1]
                if ($VirtualServer.mask -And ($VirtualServer.mask -ne '255.255.255.255') -And ($VirtualServer.mask -ne 'any') -And ($VirtualServer.mask -ne 'any6')) {
                    $cidr = Convert-MaskToCIDR($VirtualServer.mask)
                    $ObjTempVirtualServer.ip += '/' + $cidr
                }
                #log verbose ("ipport|" + $ObjTempVirtualServer.name + '|' + $ObjTempVirtualServer.ip + '|' + $ObjTempVirtualServer.port + '|' + $VirtualServer.mask)
            }

            if (Get-Member -InputObject $VirtualServer -name 'trafficMatchingCriteria'){
                $MatchingTrafficCriteria = $LoadBalancerObjects.TrafficMatchings[$VirtualServer.trafficMatchingCriteria]
                if ($MatchingTrafficCriteria) {
                    if ($MatchingTrafficCriteria.destinationaddresslist) {
                        $AddressList = $MatchingTrafficCriteria.destinationaddresslist
                        if ($AddressList -And $AddressList.length -gt 0) {
                            $ObjTempVirtualServer.ip = $AddressList -join ','
                        }
                    } elseif ($MatchingTrafficCriteria.destinationaddressinline) {
                        $ObjTempVirtualServer.ip = $MatchingTrafficCriteria.destinationaddressinline + $ObjTempVirtualServer.ip
                        $ObjTempVirtualServer.trafficgroup = $TrafficGroupDict["/" + $VirtualServer.partition + "/" + $MatchingTrafficCriteria.destinationaddressinline]
                    }
                    if ($MatchingTrafficCriteria.destinationportlist) {
                        $PortList = $MatchingTrafficCriteria.destinationportlist
                        if ($PortList -And $PortList.length -gt 0) {
                            $ObjTempVirtualServer.port = $PortList -join ','
                        }
                    } elseif ($MatchingTrafficCriteria.destinationportinline) {
                        $ObjTempVirtualServer.port = $MatchingTrafficCriteria.destinationportinline
                    }
                }
            }

            if (($ObjTempVirtualServer.port) -eq 0) {
                $ObjTempVirtualServer.port = "Any"
            }

            if (Get-Member -inputobject $VirtualServer -name 'pool') {
                $ObjTempVirtualServer.defaultpool = $VirtualServer.pool
            }

            if (Get-Member -inputobject $VirtualServer -name 'ipProtocol') {
                $ObjTempVirtualServer.protocol = $VirtualServer.ipProtocol
            }

            #Set the ssl profile to None by default, then check if there's an SSL profile and
            $ObjTempVirtualServer.httpprofile = "None";
            $ObjTempVirtualServer.compressionprofile = "None";
            $ObjTempVirtualServer.profiletype = "Standard";

            Foreach ($Profile in $VirtualServer.profilesReference.items) {
                if ($ProfileDict[$Profile.fullPath]) {
                    switch ($ProfileDict[$Profile.fullPath].kind) {
                        "tm:ltm:profile:udp:udpstate" {
                            $ObjTempVirtualServer.profiletype = "UDP"
                        }
                        "tm:ltm:profile:http-compression:http-compressionstate" {
                            $ObjTempVirtualServer.compressionprofile = $Profile.fullPath
                        }
                        "tm:ltm:profile:client-ssl:client-sslstate" {
                            $ObjTempVirtualServer.sslprofileclient += $Profile.fullPath
                        }
                        "tm:ltm:profile:server-ssl:server-sslstate" {
                            $ObjTempVirtualServer.sslprofileserver += $Profile.fullPath
                        }
                        "tm:ltm:profile:fastl4:fastl4state" {
                            $ObjTempVirtualServer.profiletype = "Fast L4"
                        }
                        "tm:ltm:profile:fasthttp:fasthttpstate" {
                            $ObjTempVirtualServer.profiletype = "Fast HTTP"
                        }
                        "tm:ltm:profile:http:httpstate" {
                            $ObjTempVirtualServer.httpprofile = $Profile.fullPath
                        }
                        default {
                            $ObjTempVirtualServer.otherprofiles += $Profile.fullPath
                            #log verbose ( "Unhandled profile|" + $ProfileDict[$Profile.fullPath].kind + "|" + $Profile.fullPath )
                        }
                    }
                }
            }

            if ($null -eq $ObjTempVirtualServer.sslprofileclient) {
                $ObjTempVirtualServer.sslprofileclient += "None";
            }
            if ($null -eq $ObjTempVirtualServer.sslprofileserver) {
                $ObjTempVirtualServer.sslprofileserver += "None";
            }
            if ($null -eq $ObjTempVirtualServer.otherprofiles) {
                $ObjTempVirtualServer.otherprofiles += "None";
            }

            #Get the iRules of the Virtual server
            $ObjTempVirtualServer.irules = @();
            if (Get-Member -inputobject $VirtualServer -name 'rules') {
                Foreach ($rule in $VirtualServer.rules) {
                    $ObjTempVirtualServer.irules += $rule

                    $iRule = $LoadBalancerObjects.iRules[$rule]
                    if ($iRule) {
                        $iRule.virtualservers += $ObjTempVirtualServer.name
                        if ($iRule.pools.Count -gt 0) {
                            $ObjTempVirtualServer.pools += [array]$iRule.pools
                        }
                        Foreach ($DatagroupName in $iRule.datagroups ) {
                            $Datagroup = $LoadBalancerObjects.DataGroups[$DatagroupName]
                            if ($Datagroup -and $Datagroup.pools -and $Datagroup.pools.Count -gt 0) {
                                $ObjTempVirtualServer.pools += [array]$Datagroup.pools
                            }
                        }
                    } else {
                        log error "iRule $rule not found (zero length?) for ${ObjTempVirtualServer.name} on $LoadBalancerName"
                    }
                }
            }

            #Get the policy reference for each of the virtual server
            $ObjTempVirtualServer.policies = @();

            #hard coded check parameter to avoid the situation that every policy ref link has to be opened
            if($VirtualServer.policiesReference -match "items=System.Object"){
                try {
                    log verbose ("Polling policy for " + $VirtualServer.fullPath)

                    $uri = "https://$LoadBalancerIP/mgmt/tm/ltm/virtual/" + $VirtualServer.fullPath.replace("/", "~") + "/policies"
                    $Response = Invoke-WebRequest -WebSession $Session -Uri $uri | ConvertFrom-Json -AsHashtable

                    ForEach ($PolicyReference in $Response.items){
                        $ObjTempVirtualServer.policies += $PolicyReference.fullPath
                    }
                    ForEach ($PolicyName in $ObjTempVirtualServer.policies){
                        #add LBname also to policy class
                        $TempLBlink = $PolicyName
                        $LoadBalancerObjects.Policies[$TempLBlink].virtualservers += $VirtualServer.fullPath

                        $LinkedPolicy = $LoadBalancerObjects.Policies[$TempLBlink]
                        if ($LinkedPolicy.pools.Count -gt 0) {
                            $ObjTempVirtualServer.pools += [array]$LinkedPolicy.pools
                        }
                    }
                } catch {
                    log error "Policy on ${VirtualServer.policiesReference} not found for ${VirtualServer.name} on $LoadBalancerName"
                }
            } else {
                $ObjTempVirtualServer.policies += "None"
            }

            #Get the persistence profile of the Virtual server

            if (Get-Member -inputobject $VirtualServer -name 'persist') {
                $ObjTempVirtualServer.persistence += "/" + $VirtualServer.persist.partition + "/" + $VirtualServer.persist.name
                if (Get-Member -inputobject $VirtualServer -name 'fallbackPersistence') {
                    $ObjTempVirtualServer.persistence += $VirtualServer.fallbackPersistence
                }
            } else {
                $ObjTempVirtualServer.persistence += "None"
            }

            if ($ObjTempVirtualServer.defaultpool) {
                $ObjTempVirtualServer.pools += $ObjTempVirtualServer.defaultpool
            }

            $ObjTempVirtualServer.pools = $ObjTempVirtualServer.pools | Sort-Object -Unique

            Try {
                $ObjTempVirtualServer.sourcexlatetype = $VirtualServer.sourceAddressTranslation.type
            } Catch {
                $ObjTempVirtualServer.sourcexlatetype = "OLDVERSION"
            }
            Try {
                $ObjTempVirtualServer.sourcexlatepool = $VirtualServer.sourceAddressTranslation.pool
            } Catch {
                $ObjTempVirtualServer.sourcexlatepool = ""
            }

            if ($Global:Bigipreportconfig.Settings.iRules.enabled -eq $false) {
                #Hiding iRules to the users
                $ObjTempVirtualServer.irules = @();
            }

            if (Get-Member -inputobject $VirtualServer -name 'vlans') {
                $ObjTempVirtualServer.vlans = $VirtualServer.vlans
            }

            if (Get-Member -inputobject $VirtualServer -name 'vlansEnabled') {
                $ObjTempVirtualServer.vlanstate = "enabled"
            } elseif (Get-Member -inputobject $VirtualServer -name 'vlansDisabled') {
                $ObjTempVirtualServer.vlanstate = "disabled"
            }

            $VirtualServerSASMPolicies = $LoadBalancerObjects.ASMPolicies.values | Where-Object { $_.virtualServers -contains $ObjTempVirtualServer.name }

            if ($null -ne $VirtualServerSASMPolicies) {
                $ObjTempVirtualServer.asmPolicies = $VirtualServerSASMPolicies.name
            }

            $ObjTempVirtualServer.availability = $VirtualStatsDict[$ObjTempVirtualServer.name].'status.availabilityState'.description
            $ObjTempVirtualServer.enabled = $VirtualStatsDict[$ObjTempVirtualServer.name].'status.enabledState'.description

            #Connection statistics
            $ObjTempVirtualServer.currentconnections = $VirtualStatsDict[$ObjTempVirtualServer.name].'clientside.curConns'.value
            $ObjTempVirtualServer.maximumconnections = $VirtualStatsDict[$ObjTempVirtualServer.name].'clientside.maxConns'.value

            #CPU statistics
            $ObjTempVirtualServer.cpuavg5sec = $VirtualStatsDict[$ObjTempVirtualServer.name].'fiveSecAvgUsageRatio'.value
            $ObjTempVirtualServer.cpuavg1min = $VirtualStatsDict[$ObjTempVirtualServer.name].'oneMinAvgUsageRatio'.value
            $ObjTempVirtualServer.cpuavg5min = $VirtualStatsDict[$ObjTempVirtualServer.name].'fiveMinAvgUsageRatio'.value

            $LoadBalancerObjects.VirtualServers.add($ObjTempVirtualServer.name, $ObjTempVirtualServer)
        }
    } Catch {
        $Line = $_.InvocationInfo.ScriptLineNumber
        log error "Unable to cache virtual servers: $_ (line $Line)"
    }

    #EndRegion

    #Region Get Orphaned Pools
    log verbose "Detecting orphaned pools"

    try {
        $VirtualServerPools = $LoadBalancerObjects.VirtualServers.Values.Pools | Sort-Object -Unique
    } catch {
        $VirtualServerPools = $()
    }
    try {
        $DataGroupPools = $LoadBalancerObjects.DataGroups.Values.pools | Sort-Object -Unique
    } catch {
        $DataGroupPools = $()
    }

    Foreach ($PoolName in $LoadBalancerObjects.Pools.Keys) {
        If ($VirtualServerPools -NotContains $PoolName -and
            $DataGroupPools -NotContains $PoolName) {
            $LoadBalancerObjects.Pools[$PoolName].orphaned = $true
        }
    }
    #EndRegion

    #Region Get Orphaned Nodes
    log verbose "Detecting orphaned nodes"

    try {
        $PoolNodes = $LoadBalancerObjects.Pools.Values.members.ip | Get-Unique
    } catch {
        $PoolNodes = $()
    }

    try {
        $iRuleNodes = $LoadBalancerObjects.iRules.Values.nodes | Foreach-Object { $_ -replace '^/.+/', ''} | Get-Unique
    } catch {
        $iRuleNodes = $()
    }

    Foreach ($Node in $LoadBalancerObjects.Nodes.Values) {
        If ($PoolNodes -NotContains $Node.ip -and $iRuleNodes -notcontains $Node.ip) {
            $LoadBalancerObjects.Nodes[$Node.name].orphaned = $true
        }
    }
    #EndRegion

}
#EndRegion Get-LTMInformation

function GetDeviceInfo {
    Param($LoadBalancerIP)

    $DevStartTime = Get-Date

    log verbose "Getting device info"

    $User = $Env:F5_USERNAME
    $Password = $Env:F5_PASSWORD

    #Create the string that is converted to Base64
    $Credentials = $User + ":" + $Password

    #Encode the string to base64
    $EncodedCreds = [System.Convert]::ToBase64String([System.Text.Encoding]::ASCII.GetBytes($Credentials))

    #Add the "Basic prefix"
    $BasicAuthValue = "Basic $EncodedCreds"

    #Prepare the headers
    $Headers = @{
        "Authorization" = $BasicAuthValue
        "Content-Type"  = "application/json"
    }

    #Create the body of the post
    $Body = @{"username" = $User; "password" = $Password; "loginProviderName" = "tmos" }

    #Convert the body to Json
    $Body = $Body | ConvertTo-Json

    $Session = New-Object Microsoft.PowerShell.Commands.WebRequestSession

    # REST login sometimes works, and sometimes does not. Try 3 times in case it's flakey
    $tries = 0
    while ($tries -lt 3) {
        try {
            $tries++
            $TokenRequest = Invoke-RestMethod -WebSession $Session -Headers $Headers -Method "POST" -Body $Body -Uri "https://$LoadBalancerIP/mgmt/shared/authn/login"
            log success "Got auth token (Try $Tries)"
            $AuthToken = $TokenRequest.token.token
            $TokenReference = $TokenRequest.token.name;
            $TokenStartTime = Get-Date -Date $TokenRequest.token.startTime

            # remove old Authorization header to use only the token
            $Session.Headers.Remove('Authorization') | Out-Null

            # Add the token to the session
            $Session.Headers.Add('X-F5-Auth-Token', $AuthToken)
            $Body = @{ timeout = 7200 } | ConvertTo-Json

            # Extend the token to 120 minutes
            Invoke-RestMethod -WebSession $Session -Method Patch -Uri https://$LoadBalancerIP/mgmt/shared/authz/tokens/$TokenReference -Body $Body | Out-Null
            $ts = New-TimeSpan -Minutes (120)
            $ExpirationTime = $TokenStartTime + $ts
            $Session.Headers.Add('Token-Expiration', $ExpirationTime)
            $tries = 99
        } catch {
            $Line = $_.InvocationInfo.ScriptLineNumber
            log info "Error getting auth token : $_ (Line $Line, Tries $tries)"
        }
    }
    if ($tries -ne 99) {
        log error "Failed to get auth token"
        Exit
    }

    $ObjLoadBalancer = New-Object -TypeName "Loadbalancer"
    $ObjLoadBalancer.ip = $LoadBalancerIP
    $ObjLoadBalancer.statusvip = New-Object -TypeName "PoolStatusVip"

    $ObjLoadBalancer.isonlydevice = $IsOnlyDevice

    $BigIPHostname = ""
    $Response = Invoke-RestMethod -WebSession $Session -Uri "https://$LoadBalancerIP/mgmt/tm/sys/global-settings"
    $BigIPHostname = $Response.hostname

    log verbose "Hostname: $BigipHostname"

    $ObjLoadBalancer.name = $BigIPHostname

    #Get information about ip, name, model and category
    $Response = Invoke-RestMethod -WebSession $Session -Uri "https://$LoadBalancerIP/mgmt/tm/sys/hardware"
    $Platform = $Response.entries.'https://localhost/mgmt/tm/sys/hardware/platform'.nestedStats.entries
    $systemInfo = $Response.entries.'https://localhost/mgmt/tm/sys/hardware/system-info'.nestedStats.entries

    $ObjLoadBalancer.model = $SystemInfo.psobject.properties.value.nestedStats.entries.platform.description
    $ObjLoadBalancer.category = $Platform.psobject.properties.value.nestedStats.entries.marketingName.description -replace "^BIG-IP ", ""

    If ($ObjLoadBalancer.category -eq "Virtual Edition") {
        # Virtual Editions is using the base registration keys as serial numbers
        $License = Invoke-RestMethod -WebSession $Session -Uri "https://$LoadBalancerIP/mgmt/tm/sys/license"
        #$RegistrationKeys = $F5.ManagementLicenseAdministration.get_registration_keys();
        $BaseRegistrationKey = $License.entries."https://localhost/mgmt/tm/sys/license/0".nestedStats.entries.registrationKey.description
        # Adding Z does not work for Tim
        #$Serial = "Z" + $BaseRegistrationKey.split("-")[-1]
        $Serial = $BaseRegistrationKey.split("-")[-1]
    } else {
        $Serial = $SystemInfo.psobject.properties.value.nestedStats.entries.bigipChassisSerialNum.description
        $BoardSerial = $SystemInfo.psobject.properties.value.nestedStats.entries.hostBoardSerialNum.description
        if ($BoardSerial -ne " ") {
            $Serial += " " + $BoardSerial
        }
    }

    $ObjLoadBalancer.serial = $Serial

    If ($ObjLoadBalancer.category -eq "VCMP") {
        #$HostHardwareInfo = $F5.SystemSystemInfo.get_hardware_information() | Where-Object { $_.name -eq "host_platform" }

        if ($HostHardwareInfo.Count -eq 1) {
            $Platform = $HostHardwareInfo.versions | Where-Object { $_.name -eq "Host platform name" }

            if ($Platform.Count -gt 0) {
                # Some models includes the disk type for some reason: "C119-SSD". Removing it.
                $ObjLoadBalancer.model = $Platform.value -replace "-.+", ""
            }
        }
    }

    $ObjLoadBalancer.statusvip.url = $StatusVIP

    #Region Cache Load balancer information
    log verbose "Fetching information"

    #Get the version information
    $Response = Invoke-RestMethod -WebSession $Session -Uri "https://$LoadBalancerIP/mgmt/tm/sys/version"

    $ObjLoadBalancer.version = $Response.entries.'https://localhost/mgmt/tm/sys/version/0'.nestedStats.entries.Version.description
    $ObjLoadBalancer.build = $Response.entries.'https://localhost/mgmt/tm/sys/version/0'.nestedStats.entries.Build.description
    #$ObjLoadBalancer.baseBuild = $VersionInformation.baseBuild
    $ObjLoadBalancer.baseBuild = "unknown"

    #Get failover status to determine if the load balancer is active
    $Response = Invoke-RestMethod -WebSession $Session -Uri "https://$LoadBalancerIP/mgmt/tm/cm/failover-status"

    $ObjLoadBalancer.active = $Response.entries.'https://localhost/mgmt/tm/cm/failover-status/0'.nestedStats.entries.status.description -eq "ACTIVE"
    $ObjLoadBalancer.color = $Response.entries.'https://localhost/mgmt/tm/cm/failover-status/0'.nestedStats.entries.color.description

    #Get sync status
    $Response = Invoke-RestMethod -WebSession $Session -Uri "https://$LoadBalancerIP/mgmt/tm/cm/sync-status"

    $ObjLoadBalancer.sync = $Response.entries.'https://localhost/mgmt/tm/cm/sync-status/0'.nestedStats.entries.color.description


    #Get provisioned modules
    $Response = Invoke-RestMethod -WebSession $Session -Uri "https://$LoadBalancerIP/mgmt/tm/sys/provision"

    $ModuleDict = c@ {}

    foreach ($Module in $Response.items) {
        if ($Module.level -ne "none") {
            if ($ModuleToDescription.keys -contains $Module.name) {
                $ModuleDescription = $ModuleToDescription[$Module.name]
            } else {
                $ModuleDescription = "No description found"
            }

            if (!($ModuleDict.keys -contains $Module.name)) {
                $ModuleDict.add($Module.name, $ModuleDescription)
            }
        }
    }

    $ObjLoadBalancer.modules = $ModuleDict

    $ObjLoadBalancer.success = $true

    $LoadBalancerObjects = c@ {}
    $LoadBalancerObjects.LoadBalancer = $ObjLoadBalancer

    $Global:ReportObjects.add($ObjLoadBalancer.ip, $LoadBalancerObjects)

    #Don't continue if this loadbalancer is not active
    If ($ObjLoadBalancer.active -or $ObjLoadBalancer.isonlydevice) {
        Get-LTMInformation -LoadBalancer $LoadBalancerObjects -Session $Session
        # Record some stats
        $StatsMsg = "Stats:"
        $StatsMsg += " VS:" + $LoadBalancerObjects.VirtualServers.Keys.Count
        $StatsMsg += " P:" + $LoadBalancerObjects.Pools.Keys.Count
        $StatsMsg += " N:" + $LoadBalancerObjects.Nodes.Keys.Count
        $StatsMsg += " R:" + $LoadBalancerObjects.iRules.Keys.Count
        $StatsMsg += " POL:" + $LoadBalancerObjects.Policies.Keys.Count
        $StatsMsg += " DG:" + $LoadBalancerObjects.DataGroups.Keys.Count
        $StatsMsg += " C:" + $LoadBalancerObjects.Certificates.Keys.Count
        $StatsMsg += " M:" + $LoadBalancerObjects.Monitors.Keys.Count
        $StatsMsg += " ASM:" + $LoadBalancerObjects.ASMPolicies.Keys.Count
        $StatsMsg += " T:" + $($(Get-Date) - $DevStartTime).TotalSeconds
        log success $StatsMsg
    } else {
        log info "Not active, and won't be indexed"
    }

    # Discard login token
    $Response = Invoke-RestMethod -WebSession $Session -Method "DELETE" -Uri ("https://$LoadBalancerIP/mgmt/shared/authz/tokens/" + $Session.Headers["X-F5-Auth-Token"] )
}

#Region Job handling
$JobsToStart = @()
Foreach ($DeviceGroup in $Global:Bigipreportconfig.Settings.DeviceGroups.DeviceGroup) {
    $IsOnlyDevice = @($DeviceGroup.Device).Count -eq 1
    $StatusVIP = $DeviceGroup.StatusVip

    $ObjDeviceGroup = New-Object -TypeName "DeviceGroup"
    $ObjDeviceGroup.name = $DeviceGroup.name

    Foreach ($Device in $DeviceGroup.Device) {
        $ObjDeviceGroup.ips += $Device
        if ($null -eq $CurrentJob) {
            $JobsToStart += $Device
        } elseif ($Device -eq $CurrentJob) {
            # CurrentJob indicates that this is a child process or a debug execution
            # also uses $IsOnlyDevice, $StatusVIP
            GetDeviceInfo($CurrentJob)
            if ($null -eq $Location) {
                log verbose "Testing, so not writing results"
            } else {
                # Output the polled load balancer to JSON data and send the parent process
                $Global:ReportObjects[$CurrentJob] | ConvertTo-Json -Compress -Depth 10
            }
            # Exit child process
            exit
        }
    }
    $Global:DeviceGroups += $ObjDeviceGroup
}
#EndRegion

################################################################################
#  Anything below this line is only executed by the main (parent) process
################################################################################

#Region Call Cache LTM information

#Collect data from each load balancer
$Global:Out = c@ {}
$Global:Out.ASMPolicies = @()
$Global:Out.Certificates = @()
$Global:Out.DataGroups = @()
$Global:Out.iRules = @()
$Global:Out.Policies = @()
$Global:Out.Monitors = @()
$Global:Out.Pools = @()
$Global:Out.Nodes = @()
$Global:Out.VirtualServers = @()

$jobs = @()
do {
    $completed = 0
    $running = 0
    $failed = 0
    foreach ($job in $jobs) {
        if ($job.HasMoreData) {
            try {
                $lines = Receive-Job -Job $job
            } catch {
                $Line = $_.InvocationInfo.ScriptLineNumber
                log error ("Receive-Job " + $job.name + $_ + " (line $line)")
                $lines = $()
            }
            Foreach ($line in $lines) {
                try {
                    $obj = ConvertFrom-Json -AsHashTable $line
                    #$obj=ConvertFrom-Json $line
                    # process contents of $obj, if log, add to global log and echo to screen, else store results.
                    if ($obj["datetime"]) {
                        log $obj.severity ($job.name + ':' + $obj.message) $obj.datetime
                    } elseif ($obj["LoadBalancer"]) {
                        $Global:ReportObjects.add($obj.LoadBalancer.ip, $obj)
                        Foreach ($thing in ("ASMPolicies", "Certificates", "DataGroups", "iRules", "Monitors", "Policies", "Pools", "Nodes", "VirtualServers")) {
                            if ($obj[$thing]) {
                                Foreach ($object in $obj.$thing.Values) {
                                    $Global:Out.$thing += $object
                                }
                            }
                        }
                    } else {
                        log error ($job.name + ':Unmatched:' + $line)
                    }
                } catch {
                    $ScriptLine = $_.InvocationInfo.ScriptLineNumber
                    log error ($job.name + ':Unparsed:' + $line + " (line $ScriptLine)")
                }
            }
        }
        if ($job.State -eq "Completed") {
            $completed++
        } elseif ($job.State -eq "Failed") {
            $failed++
        } else {
            $running++
        }
    }
    while ($JobsToStart.length -gt 0 -and $running -lt $MaxJobs) {
        $Device, [string[]]$JobsToStart = $JobsToStart
        if (! $JobsToStart) {
            # Powershell returns the last one as $null instead of an empty array
            $JobsToStart = @()
        }
        $running++
        log success ("Start-Job $Device ($running / $MaxJobs, Wait: $($JobsToStart.length))")
        $jobs += Start-Job -Name $Device -FilePath $PSCommandPath -ArgumentList $ConfigurationFile, $Device, $PSScriptRoot
    }
    Write-Host -NoNewLine ("Wait: $($JobsToStart.length), Run: $running, Done: $completed, Fail: $failed, Time: " + $($(Get-Date) - $StartTime).TotalSeconds + "  `r")
    Start-Sleep 1
} until ($JobsToStart.length -eq 0 -and $running -eq 0)
# clear the status line
Write-Host -NoNewLine "                                                                       `r"
# remove completed jobs
$jobs | Remove-Job

Function brotliCompressFile([ValidateScript({Test-Path $_})][string]$File){
    $srcFile = Get-Item -Path $File
    $newFileName = "$($srcFile.FullName).br"
    try {
        $srcFileStream = New-Object System.IO.FileStream($srcFile.FullName,([IO.FileMode]::Open),([IO.FileAccess]::Read),([IO.FileShare]::Read))
        $dstFileStream = New-Object System.IO.FileStream($newFileName,([IO.FileMode]::Create),([IO.FileAccess]::Write),([IO.FileShare]::None))
        $brotli = New-Object System.IO.Compression.BrotliStream($dstFileStream,[System.IO.Compression.CompressionLevel]::Optimal)
        $srcFileStream.CopyTo($brotli)
    } catch {
        Write-Host "$_.Exception.Message" -ForegroundColor Red
    } finally {
        $brotli.Dispose()
        $srcFileStream.Dispose()
        $dstFileStream.Dispose()
    }
}

Function Write-JSONFile {
    Param($Data, $DestinationFile)

    $DestinationTempFile = $DestinationFile + ".tmp"

    log verbose "Writing $DestinationTempFile"

    $Utf8NoBomEncoding = New-Object System.Text.UTF8Encoding $False

    if ($Outputlevel -ne "Verbose") {
        $JSONData = ConvertTo-Json -Compress -Depth 5 $Data
    } else {
        $JSONData = ConvertTo-Json -Depth 5 $Data
    }

    $StreamWriter = New-Object System.IO.StreamWriter($DestinationTempFile, $false, $Utf8NoBomEncoding, 0x10000)
    $StreamWriter.Write($JSONData)

    if (!$?) {
        log error "Failed to update the temporary pool json file"
        $Success = $false
    } else {
        $Success = $true
    }

    $StreamWriter.dispose()

    if($Global:UseBrotli) {
        brotliCompressFile($DestinationTempFile)
    }

    Return $Success
}

#Region Function Write-TemporaryFiles
Function Write-TemporaryFiles {
    # This is done to save some downtime if writing the report over a slow connection
    # or if the report is really big.

    $WriteStatuses = @()

    $Utf8NoBomEncoding = New-Object System.Text.UTF8Encoding $False

    $WriteStatuses += Write-JSONFile -DestinationFile $Global:paths.loggederrors -Data @( $Global:LoggedErrors )
    $WriteStatuses += Write-JSONFile -DestinationFile $Global:paths.devicegroups -Data @( $Global:DeviceGroups | Sort-Object name )
    $WriteStatuses += Write-JSONFile -DestinationFile $Global:paths.loadbalancers -Data @( $Global:ReportObjects.Values.LoadBalancer | Sort-Object name )
    $WriteStatuses += Write-JSONFile -DestinationFile $Global:paths.nat -Data $Global:NATdict
    $WriteStatuses += Write-JSONFile -DestinationFile $Global:paths.pools -Data @( $Global:Out.Pools | Sort-Object loadbalancer, name )
    $WriteStatuses += Write-JSONFile -DestinationFile $Global:paths.nodes -Data @( $Global:Out.Nodes | Sort-Object loadbalancer, name )
    $WriteStatuses += Write-JSONFile -DestinationFile $Global:paths.monitors -Data @( $Global:Out.Monitors | Sort-Object loadbalancer, name )
    $WriteStatuses += Write-JSONFile -DestinationFile $Global:paths.virtualservers -Data @( $Global:Out.VirtualServers | Sort-Object loadbalancer, name )
    $WriteStatuses += Write-JSONFile -DestinationFile $Global:paths.certificates -Data @( $Global:Out.Certificates | Sort-Object loadbalancer, fileName )
    $WriteStatuses += Write-JSONFile -DestinationFile $Global:paths.asmpolicies -Data @( $Global:Out.ASMPolicies | Sort-Object loadbalancer, name )
    $WriteStatuses += Write-JSONFile -DestinationFile $Global:paths.policies -Data @( $Global:Out.Policies | Sort-Object loadbalancer, name )
    $WriteStatuses += Write-JSONFile -DestinationFile $Global:paths.state -Data $Global:State

    if ($Global:Bigipreportconfig.Settings.iRules.Enabled -eq $true) {
        $WriteStatuses += Write-JSONFile -DestinationFile $Global:paths.irules -Data @($Global:Out.iRules | Sort-Object loadbalancer, name )
    } else {
        log verbose "iRule links disabled in config. Writing empty json object to $($Global:paths.irules + ".tmp")"

        $StreamWriter = New-Object System.IO.StreamWriter($($Global:paths.irules + ".tmp"), $false, $Utf8NoBomEncoding, 0x10000)

        $StreamWriter.Write("[]")

        if (!$?) {
            log error "Failed to update the temporary irules json file"
            $WriteStatuses += $false
        }

        $StreamWriter.dispose()
    }

    if ($Global:Bigipreportconfig.Settings.iRules.ShowDataGroupLinks -eq $true) {
        $WriteStatuses += Write-JSONFile -DestinationFile $Global:paths.datagroups -Data @( $Global:Out.DataGroups | Sort-Object loadbalancer, name )
    } else {
        $WriteStatuses += Write-JSONFile -DestinationFile $Global:paths.datagroups -Data @()
    }

    # write preferences last time is most accurate
    $Global:Preferences['executionTime'] = $($(Get-Date) - $StartTime).TotalMinutes
    $WriteStatuses += Write-JSONFile -DestinationFile $Global:paths.preferences -Data $Global:Preferences
    Return -not $( $WriteStatuses -Contains $false)
}
#EndRegion

#Region Check for missing data
# Verify that data from all the load balancers has been indexed by checking the pools variable
$MissingData = $false
$FailedDevices= @()
$IncompleteDeviceGroups = @{}

log verbose "Checking for missing data"
# For every load balancer IP we will check that no pools or virtual servers are missing
Foreach ($DeviceGroup in $Global:Bigipreportconfig.Settings.DeviceGroups.DeviceGroup) {
    $DeviceGroupHasData = $False
    $DeviceGroupMissingData = $false
    ForEach ($Device in $DeviceGroup.Device) {
        $FailedDevice = $False
        $LoadBalancerObjects = $Global:ReportObjects[$Device]
        If ($LoadBalancerObjects) {
            $LoadBalancer = $LoadBalancerObjects.LoadBalancer
            $LoadBalancerName = $LoadBalancer.name
            # Only check for load balancers that is alone in a device group, or active
            if ($LoadBalancer.active -or $LoadBalancer.isonlydevice) {
                $DeviceGroupHasData = $True
                If ($LoadBalancerObjects.VirtualServers.Count -eq 0) {
                    log error "$LoadBalancerName does not have any Virtual Server data"
                    $MissingData = $true
                    $FailedDevice = $true
                }
                If ($LoadBalancerObjects.Pools.Count -eq 0) {
                    log error "$LoadBalancerName does not have any Pool data"
                    $MissingData = $true
                    $FailedDevice = $true
                }
                If ($LoadBalancerObjects.Nodes.Count -eq 0) {
                    log error "$LoadBalancerName does not have any Node data"
                    $MissingData = $true
                    $FailedDevice = $true
                }
                #just as information
                If ($LoadBalancerObjects.Policies.Count -eq 0) {
                    log verbose "$LoadBalancerName does not have any Policy data"
                }
                If ($LoadBalancerObjects.Monitors.Count -eq 0) {
                    log error "$LoadBalancerName does not have any Monitor data"
                    $MissingData = $true
                    $FailedDevice = $true
                }
                If ($LoadBalancerObjects.iRules.Count -eq 0) {
                    log error "$LoadBalancerName does not have any iRule data"
                    $MissingData = $true
                    $FailedDevice = $true
                }
                if ($LoadBalancerObjects.Nodes.Count -eq 0) {
                    log error "$LoadBalancerName does not have any Node data"
                    $MissingData = $true
                    $FailedDevice = $true
                }
                if ($LoadBalancerObjects.DataGroups.Count -eq 0) {
                    log error "$LoadBalancerName does not have any Data group data"
                    $MissingData = $true
                    $FailedDevice = $true
                }
                if ($LoadBalancerObjects.Certificates.Count -eq 0) {
                    log error "$LoadBalancerName does not have any Certificate data"
                    $MissingData = $true
                    $FailedDevice = $true
                }
            }
        } Else {
            log error "$Device does not seem to have been indexed"
            $MissingData = $true
            $FailedDevice = $true
        }
        If ($FailedDevice) {
            $FailedDevices += $Device
            $DeviceGroupMissingData = $true
        }
    }
    If (-Not $DeviceGroupHasData) {
        log error "Missing data from device group containing $($DeviceGroup.Device -Join ", ")."
        $MissingData = $true
        $DeviceGroupMissingData = $true
    }

    if ($DeviceGroupMissingData) {
        $DeviceGroupKey = ConvertTo-Json -Compress -InputObject @(
            $DeviceGroup.Device | Sort-Object -Unique
        )
        $IncompleteDeviceGroups[$DeviceGroupKey] = $true
    }
}

if ($MissingData) {
    log error "Missing data, run script with xml and a loadbalancer name for more information"
    log info "Trying to use data from the previous execution"

    $TemporaryCache = @{}
    ForEach($Path in $Global:paths.Keys | Where-Object { $_ -notin @("preferences", "nat", "state")}) {
        # Empty arrays are read as $null for some reason
        try {
            $Content = Get-Content $Global:paths[$Path] | ConvertFrom-Json -AsHashTable
        } catch {
            $Content = @()
        }
        $TemporaryCache[$Path] = $Content
    }

    ForEach($Device in $FailedDevices){
        log info "Trying to load the data for $Device from the previous execution"
        try {
            $LoadBalancerObj = $TemporaryCache['loadbalancers'] | Where-Object { $_.ip -eq $Device }

            $LoadBalancerName = $LoadBalancerObj.Name

            $Global:ReportObjects[$LoadBalancerName] = @{}
            $LoadbalancerObj = $TemporaryCache['loadbalancers'] | Where-Object { $_.name -eq $LoadBalancerName }
            $LoadBalancerObj.success = $false
            $Global:ReportObjects[$LoadBalancerName]["LoadBalancer"] = $LoadbalancerObj

            # This could be so much shorter if we used the same keys in paths and Out
            $Global:Out.iRules += $TemporaryCache['irules'] | Where-Object { $_.loadbalancer -eq $LoadBalancerName }
            $Global:Out.Pools += $TemporaryCache['pools'] | Where-Object { $_.loadbalancer -eq $LoadBalancerName }
            $Global:Out.Nodes += $TemporaryCache['nodes'] | Where-Object { $_.loadbalancer -eq $LoadBalancerName }
            $Global:Out.Monitors += $TemporaryCache['monitors'] | Where-Object { $_.loadbalancer -eq $LoadBalancerName }
            $Global:Out.VirtualServers += $TemporaryCache['virtualservers'] | Where-Object { $_.loadbalancer -eq $LoadBalancerName }
            $Global:Out.Certificates += $TemporaryCache['certificates'] | Where-Object { $_.loadbalancer -eq $LoadBalancerName }
            $Global:Out.ASMPolicies += $TemporaryCache['asmpolicies'] | Where-Object { $_.loadbalancer -eq $LoadBalancerName }
            $Global:Out.Policies += $TemporaryCache['policies'] | Where-Object { $_.loadbalancer -eq $LoadBalancerName }
            $Global:Out.DataGroups += $TemporaryCache['datagroups'] | Where-Object { $_.loadbalancer -eq $LoadBalancerName }
        } catch {
            log error "Failed to fetch previous data matching device $Device"
            if (-not $Global:Bigipreportconfig.Settings.ErrorReportAnyway -eq $true) {
                log error "Missing load balancer data, no report will be written"
                Send-Errors
                Exit
            }
            # If the option to write anyway is enabled we'll continue trying to get cached data from the next device
            Continue
        }
    }
} else {
    log success "No missing data was detected, sending alerts and compiling the report"
}

#EndRegion

#Region Stateful checks

# Init script state template

if (Test-Path $Global:paths.state) {
    $Global:State = Get-Content $Global:paths.state | ConvertFrom-Json -AsHashtable
    # If the script version does not exist or the script version is different
    # we need to create a new state to ensure that the script logic and
    # state object is compatible
    If (-not $Global:State.ContainsKey('scriptVersion') -or $Global:ScriptVersion -ne $Global:State.scriptVersion){
        log verbose "Script version been changed, forcing creation of new state file"
        $Global:State = @{
            scriptVersion = $Global:ScriptVersion
        }
    }
} Else {
    $Global:State = @{
        scriptVersion = $Global:ScriptVersion
    }
}

# Alerts
. modules/Get-ExpiredCertificates.ps1
$Global:State["certificateAlerts"] = Get-ExpiredCertificates -Devices $ReportObjects -State $State -AlertConfig $Bigipreportconfig.Settings.Alerts.CertificateExpiration -SlackWebHook $SlackWebHook

. modules/Get-SupportEntitlements.ps1
$Global:State["supportStates"] = Get-SupportEntitlements -Devices $ReportObjects -State $State -SupportCheckConfig $Bigipreportconfig.Settings.SupportCheck -AlertConfig $Bigipreportconfig.Settings.Alerts.FailedSupportChecks -SlackWebHook $SlackWebHook

. modules/Get-FailedDeviceAlerts.ps1
$Global:State["failedDevices"] = Get-FailedDeviceAlerts -Devices $ReportObjects -State $State -AlertConfig $Bigipreportconfig.Settings.Alerts.FailedDevices -SlackWebHook $SlackWebHook

#End Region

#Region Shared duplicate suppression functions

$VerifiedHATopologyCache = @{}

function Get-VerifiedHATopology {
    param($DeviceGroup)

    # Never suppress duplicates using incomplete or cached device data.
    $DeviceGroupKey = ConvertTo-Json -Compress -InputObject @(
        $DeviceGroup.Device | Sort-Object -Unique
    )

    if ($IncompleteDeviceGroups.ContainsKey($DeviceGroupKey)) {
        log verbose "Skipping duplicate suppression for incomplete device group containing $($DeviceGroup.Device -join ', ')"
        return
    }

    if ($VerifiedHATopologyCache.ContainsKey($DeviceGroupKey)) {
        foreach ($Group in $VerifiedHATopologyCache[$DeviceGroupKey]) {
            ,$Group
        }
        return
    }

    $VerifiedGroups = @{}
    $ConsistentGroups = [System.Collections.Generic.List[object]]::new()

    foreach ($Device in $DeviceGroup.Device) {
        $DeviceObjects = $Global:ReportObjects[$Device]

        if (-not $DeviceObjects -or
            -not $DeviceObjects.ContainsKey("SyncFailoverGroup") -or
            -not $DeviceObjects.ContainsKey("SyncFailoverMembers") -or
            -not $DeviceObjects.SyncFailoverGroup -or
            -not $DeviceObjects.SyncFailoverMembers) {
            continue
        }

        $DeviceName = $DeviceObjects.LoadBalancer.name

        $Members = @(
            $DeviceObjects.SyncFailoverMembers |
                Sort-Object -Unique
        )

        if ($Members.Count -lt 2 -or
            $Members -notcontains $DeviceName) {
            continue
        }

        # Group identity includes both the name and complete membership.
        $GroupKey = ConvertTo-Json -Compress -InputObject @(
            $DeviceObjects.SyncFailoverGroup
            $Members
        )

        if (-not $VerifiedGroups.ContainsKey($GroupKey)) {
            $VerifiedGroups[$GroupKey] = @{}
        }

        $VerifiedGroups[$GroupKey][$DeviceName] = $DeviceObjects
    }

    foreach ($Group in $VerifiedGroups.Values) {
        if ($Group.Count -lt 2) {
            continue
        }

        $Reference = $Group.Values | Select-Object -First 1
        $ExpectedMembers = @(
            $Reference.SyncFailoverMembers | Sort-Object -Unique
        )
        $ExpectedGroup = $Reference.SyncFailoverGroup
        $Consistent = $true

        foreach ($Device in $DeviceGroup.Device) {
            $Observed = $Global:ReportObjects[$Device]

            if (-not $Observed -or
                -not $Observed.ContainsKey("SyncFailoverGroup") -or
                -not $Observed.ContainsKey("SyncFailoverMembers") -or
                -not $Observed.SyncFailoverGroup -or
                -not $Observed.SyncFailoverMembers) {
                continue
            }

            $ObservedName = $Observed.LoadBalancer.name
            $ObservedMembers = @(
                $Observed.SyncFailoverMembers | Sort-Object -Unique
            )

            # Ignore independent HA clusters with no overlapping members.
            $Overlap = @(
                $ObservedMembers | Where-Object {
                    $_ -in $ExpectedMembers
                }
            )

            if ($ObservedName -notin $ExpectedMembers -and
                $Overlap.Count -eq 0) {
                continue
            }

            if ($Observed.SyncFailoverGroup -ne $ExpectedGroup -or
                $ObservedName -notin $ExpectedMembers -or
                (Compare-Object -ReferenceObject $ExpectedMembers `
                    -DifferenceObject $ObservedMembers)) {
                $Consistent = $false
                log info "Conflicting HA membership reported by $ObservedName; skipping duplicate suppression for $ExpectedGroup"
                break
            }
        }

        if ($Consistent) {
            $ConsistentGroups.Add($Group)
        }
    }

    $VerifiedHATopologyCache[$DeviceGroupKey] = $ConsistentGroups

    foreach ($Group in $ConsistentGroups) {
        ,$Group
    }
}

function Get-VerifiedHAGroups {
    param(
        $DeviceGroup,
        [string[]]$RequiredObjects
    )

    foreach ($Group in @(Get-VerifiedHATopology -DeviceGroup $DeviceGroup)) {
        $EligibleDevices = @{}

        foreach ($DeviceName in $Group.Keys) {
            $DeviceObjects = $Group[$DeviceName]
            $Complete = $true

            foreach ($RequiredObject in $RequiredObjects) {
                if (-not $DeviceObjects.ContainsKey($RequiredObject)) {
                    $Complete = $false
                    break
                }
            }

            if ($Complete) {
                $EligibleDevices[$DeviceName] = $DeviceObjects
            }
        }

        if ($EligibleDevices.Count -ge 2) {
            ,$EligibleDevices
        }
    }
}

$RepresentativeDeviceCache = @{}

function Get-RepresentativeDevice {
    param(
        [System.Collections.IDictionary]$GroupDevices,
        [string]$ObjectType
    )

    if ($GroupDevices.Count -lt 2) {
        return $null
    }

    $CacheKey = ConvertTo-Json -Compress -InputObject @(
        $GroupDevices.Keys | Sort-Object
    )

    if ($RepresentativeDeviceCache.ContainsKey($CacheKey)) {
        $Cached = $RepresentativeDeviceCache[$CacheKey]

        if ($null -ne $Cached) {
            log info "Using $($Cached.Device) as representative for $ObjectType (traffic group $($Cached.TrafficGroup), unit ID $($Cached.UnitId))"
            return $Cached.Device
        }

        return $null
    }

    # Cache unsuccessful selections as well.
    $RepresentativeDeviceCache[$CacheKey] = $null

    $ReferenceDeviceName = @($GroupDevices.Keys | Sort-Object)[0]
    $ReferenceObjects = $GroupDevices[$ReferenceDeviceName]

    if (-not $ReferenceObjects.ContainsKey("TrafficGroupUnitIds") -or
        -not $ReferenceObjects.TrafficGroupUnitIds) {
        return $null
    }

    $CandidateGroups = @(
        foreach ($TrafficGroup in $ReferenceObjects.TrafficGroupUnitIds.Keys) {
            $UnitId = [int]$ReferenceObjects.TrafficGroupUnitIds[$TrafficGroup]

            if ($UnitId -gt 0 -and
                $TrafficGroup -ne "/Common/traffic-group-local-only") {
                [PSCustomObject]@{
                    Name = $TrafficGroup
                    UnitId = $UnitId
                }
            }
        }
    ) | Sort-Object UnitId, Name

    foreach ($Candidate in $CandidateGroups) {
        $ActiveOwners = @()
        $CandidateValid = $true

        foreach ($CandidateDevice in $GroupDevices.Keys) {
            $CandidateObjects = $GroupDevices[$CandidateDevice]

            if (-not $CandidateObjects.ContainsKey("TrafficGroupUnitIds") -or
                -not $CandidateObjects.ContainsKey("TrafficGroupOwners")) {
                $CandidateValid = $false
                break
            }

            $UnitIds = $CandidateObjects.TrafficGroupUnitIds
            $Owners = $CandidateObjects.TrafficGroupOwners

            if (-not $UnitIds -or
                -not $UnitIds.ContainsKey($Candidate.Name) -or
                [int]$UnitIds[$Candidate.Name] -ne $Candidate.UnitId -or
                -not $Owners -or
                -not $Owners.ContainsKey($Candidate.Name)) {
                $CandidateValid = $false
                break
            }

            $ActiveOwners += [string]$Owners[$Candidate.Name]
        }

        $UniqueOwners = @($ActiveOwners | Sort-Object -Unique)

        if ($CandidateValid -and
            $UniqueOwners.Count -eq 1 -and
            $GroupDevices.ContainsKey($UniqueOwners[0])) {

            $Representative = $UniqueOwners[0]

            $RepresentativeDeviceCache[$CacheKey] = @{
                Device = $Representative
                TrafficGroup = $Candidate.Name
                UnitId = $Candidate.UnitId
            }

            log info "Using $Representative as representative for $ObjectType (traffic group $($Candidate.Name), unit ID $($Candidate.UnitId))"

            return $Representative
        }
    }

    return $null
}

#EndRegion

#Region Filter virtual servers by traffic group ownership

# Mark non-owner duplicates without removing virtual server objects.
$NonOwnerVirtualServers = @{}

foreach ($GroupDevices in @(
    foreach ($DeviceGroup in $Global:Bigipreportconfig.Settings.DeviceGroups.DeviceGroup) {
        Get-VerifiedHAGroups -DeviceGroup $DeviceGroup -RequiredObjects @("TrafficGroupOwners", "VirtualServers")
    }
)) {

    foreach ($DeviceName in $GroupDevices.Keys) {
        $DeviceObjects = $GroupDevices[$DeviceName]
        $Owners = $DeviceObjects.TrafficGroupOwners

        foreach ($VirtualServer in $DeviceObjects.VirtualServers.Values) {
            $TrafficGroup = $VirtualServer.trafficgroup

            if (-not $TrafficGroup -or
                $TrafficGroup -eq "/Common/traffic-group-local-only") {
                continue
            }

            $Owner = $Owners[$TrafficGroup]

            if (-not $Owner -or
                $Owner -eq $DeviceName -or
                -not $GroupDevices.ContainsKey($Owner)) {
                continue
            }

            $OwnerObjects = $GroupDevices[$Owner]

            # Require consistent ownership across participating HA members.
            $OwnershipAgrees = $true

            foreach ($PeerObjects in $GroupDevices.Values) {
                if (-not $PeerObjects.TrafficGroupOwners -or
                    $PeerObjects.TrafficGroupOwners[$TrafficGroup] -ne $Owner) {
                    $OwnershipAgrees = $false
                    break
                }
            }

            if (-not $OwnershipAgrees) {
                continue
            }

            # Never suppress a VIP without a matching owner-side VIP.
            $OwnerVirtualServer = $OwnerObjects.VirtualServers[$VirtualServer.name]

            if (-not $OwnerVirtualServer -or
                $OwnerVirtualServer.trafficgroup -ne $TrafficGroup) {
                continue
            }

            $Key = "$DeviceName|$($VirtualServer.name)"
            $NonOwnerVirtualServers[$Key] = $true
        }
    }
}

foreach ($VirtualServer in $Global:Out.VirtualServers) {
    $VirtualServer["isNonOwnerDuplicate"] = $NonOwnerVirtualServers.ContainsKey(
        "$($VirtualServer.loadbalancer)|$($VirtualServer.name)"
    )
}

log info "Marked $($NonOwnerVirtualServers.Count) non-owner duplicate virtual servers"

#EndRegion

#Region Filter pools by virtual server ownership

$NonOwnerPools = @{}

foreach ($GroupDevices in @(
    foreach ($DeviceGroup in $Global:Bigipreportconfig.Settings.DeviceGroups.DeviceGroup) {
        Get-VerifiedHAGroups -DeviceGroup $DeviceGroup -RequiredObjects @("TrafficGroupOwners", "VirtualServers", "Pools")
    }
)) {

    foreach ($DeviceName in $GroupDevices.Keys) {

        $DeviceObjects = $GroupDevices[$DeviceName]
        $PoolReferences = @{}

        foreach ($VirtualServer in $DeviceObjects.VirtualServers.Values) {
            foreach ($PoolName in $VirtualServer.pools) {
                if (-not $PoolName) { continue }

                if (-not $PoolReferences.ContainsKey($PoolName)) {
                    $PoolReferences[$PoolName] = @()
                }

                $PoolReferences[$PoolName] += $VirtualServer
            }
        }

        foreach ($Pool in $DeviceObjects.Pools.Values) {

            if ($Pool.orphaned -or
                -not $PoolReferences.ContainsKey($Pool.name)) {
                continue
            }

            $Suppress = $true

            foreach ($VirtualServer in $PoolReferences[$Pool.name]) {

                $VIPKey = "$DeviceName|$($VirtualServer.name)"

                if (-not $NonOwnerVirtualServers.ContainsKey($VIPKey)) {
                    $Suppress = $false
                    break
                }

                $TrafficGroup = $VirtualServer.trafficgroup
                $Owner = $DeviceObjects.TrafficGroupOwners[$TrafficGroup]

                if (-not $Owner -or
                    $Owner -eq $DeviceName -or
                    -not $GroupDevices.ContainsKey($Owner)) {
                    $Suppress = $false
                    break
                }

                $OwnerObjects = $GroupDevices[$Owner]
                $OwnerVIP = $OwnerObjects.VirtualServers[$VirtualServer.name]

                if ($OwnerObjects.TrafficGroupOwners[$TrafficGroup] -ne $Owner -or
                    -not $OwnerVIP -or
                    $OwnerVIP.trafficgroup -ne $TrafficGroup -or
                    $NonOwnerVirtualServers.ContainsKey("$Owner|$($VirtualServer.name)") -or
                    $OwnerVIP.pools -notcontains $Pool.name -or
                    -not $OwnerObjects.Pools.ContainsKey($Pool.name)) {

                    $Suppress = $false
                    break
                }
            }

            if ($Suppress) {
                $NonOwnerPools["$DeviceName|$($Pool.name)"] = $true
            }
        }
    }
}

# Deduplicate orphaned pools by representative device.

foreach ($GroupDevices in @(
    foreach ($DeviceGroup in $Global:Bigipreportconfig.Settings.DeviceGroups.DeviceGroup) {
        Get-VerifiedHAGroups -DeviceGroup $DeviceGroup -RequiredObjects @("TrafficGroupOwners", "TrafficGroupUnitIds", "VirtualServers", "Pools")
    }
)) {

    $RepresentativeDevice = Get-RepresentativeDevice -GroupDevices $GroupDevices -ObjectType "orphaned pools"

    if (-not $RepresentativeDevice) {
        log info "Unable to establish representative device for orphaned pools; retaining all copies"
        continue
    }

    $RepresentativeObjects = $GroupDevices[$RepresentativeDevice]

    $RepresentativeReferences = @{}

    foreach ($VIP in $RepresentativeObjects.VirtualServers.Values) {
        foreach ($PoolName in $VIP.pools) {
            if ($PoolName) {
                $RepresentativeReferences[$PoolName] = $true
            }
        }
    }

    foreach ($DeviceName in $GroupDevices.Keys) {

        if ($DeviceName -eq $RepresentativeDevice) {
            continue
        }

        $DeviceObjects = $GroupDevices[$DeviceName]
        $LocalReferences = @{}

        foreach ($VIP in $DeviceObjects.VirtualServers.Values) {
            foreach ($PoolName in $VIP.pools) {
                if ($PoolName) {
                    $LocalReferences[$PoolName] = $true
                }
            }
        }

        foreach ($Pool in $DeviceObjects.Pools.Values) {

            if (-not $Pool.orphaned -or
                $LocalReferences.ContainsKey($Pool.name) -or
                $RepresentativeReferences.ContainsKey($Pool.name)) {
                continue
            }

            $RepresentativePool = $RepresentativeObjects.Pools[$Pool.name]

            if (-not $RepresentativePool -or
                -not $RepresentativePool.orphaned) {
                continue
            }

            $NonOwnerPools["$DeviceName|$($Pool.name)"] = $true
        }
    }
}

foreach ($Pool in $Global:Out.Pools) {
    $Pool["isNonOwnerDuplicate"] = $NonOwnerPools.ContainsKey(
        "$($Pool.loadbalancer)|$($Pool.name)"
    )
}

log info "Marked $($NonOwnerPools.Count) non-owner duplicate pools"

#EndRegion

#Region Filter iRules by virtual server ownership

$NonOwneriRules = @{}

foreach ($GroupDevices in @(
    foreach ($DeviceGroup in $Global:Bigipreportconfig.Settings.DeviceGroups.DeviceGroup) {
        Get-VerifiedHAGroups -DeviceGroup $DeviceGroup -RequiredObjects @("TrafficGroupOwners", "VirtualServers", "iRules")
    }
)) {

    # Select a representative device using the lowest shared
    # floating traffic-group unit ID and verified active ownership.
    $RepresentativeDevice = Get-RepresentativeDevice -GroupDevices $GroupDevices -ObjectType "unattached iRules"

    if (-not $RepresentativeDevice) {
        log info "Unable to establish representative device for unattached iRules; retaining all copies"
    }

    foreach ($DeviceName in $GroupDevices.Keys) {

        $DeviceObjects = $GroupDevices[$DeviceName]

        # Index iRules referenced by visible local virtual servers.
        $VisibleRuleReferences = @{}

        foreach ($VirtualServer in $DeviceObjects.VirtualServers.Values) {
            if ($NonOwnerVirtualServers.ContainsKey(
                "$DeviceName|$($VirtualServer.name)"
            )) {
                continue
            }

            foreach ($RuleName in $VirtualServer.irules) {
                if ($RuleName) {
                    $VisibleRuleReferences[$RuleName] = $true
                }
            }
        }

        foreach ($Rule in $DeviceObjects.iRules.Values) {

            if ($VisibleRuleReferences.ContainsKey($Rule.name)) {
                continue
            }

            $Suppress = $true

            if (-not $Rule.virtualservers) {

                if ($RepresentativeDevice -and
                    $DeviceName -ne $RepresentativeDevice) {

                    $OwnerRule = $GroupDevices[$RepresentativeDevice].iRules[$Rule.name]

                    if ($OwnerRule -and
                        -not $OwnerRule.virtualservers -and
                        $OwnerRule.definition -ceq $Rule.definition) {

                        $NonOwneriRules["$DeviceName|$($Rule.name)"] = $true
                    }
                }

                continue
            }

            foreach ($VIPName in $Rule.virtualservers) {

                $VirtualServer = $DeviceObjects.VirtualServers[$VIPName]

                if (-not $VirtualServer -or
                    $VirtualServer.irules -notcontains $Rule.name -or
                    -not $NonOwnerVirtualServers.ContainsKey("$DeviceName|$VIPName")) {

                    $Suppress = $false
                    break
                }

                $TrafficGroup = $VirtualServer.trafficgroup
                $Owner = $DeviceObjects.TrafficGroupOwners[$TrafficGroup]

                if (-not $Owner -or
                    $Owner -eq $DeviceName -or
                    -not $GroupDevices.ContainsKey($Owner)) {

                    $Suppress = $false
                    break
                }

                $OwnerObjects = $GroupDevices[$Owner]
                $OwnerVIP = $OwnerObjects.VirtualServers[$VIPName]
                $OwnerRule = $OwnerObjects.iRules[$Rule.name]

                if ($OwnerObjects.TrafficGroupOwners[$TrafficGroup] -ne $Owner -or
                    -not $OwnerVIP -or
                    $OwnerVIP.trafficgroup -ne $TrafficGroup -or
                    $NonOwnerVirtualServers.ContainsKey("$Owner|$VIPName") -or
                    $OwnerVIP.irules -notcontains $Rule.name -or
                    -not $OwnerRule -or
                    $OwnerRule.definition -cne $Rule.definition -or
                    $OwnerRule.virtualservers -notcontains $VIPName) {

                    $Suppress = $false
                    break
                }
            }

            if ($Suppress) {
                $NonOwneriRules["$DeviceName|$($Rule.name)"] = $true
            }
        }
    }
}

foreach ($Rule in $Global:Out.iRules) {
    $Rule["isNonOwnerDuplicate"] = $NonOwneriRules.ContainsKey(
        "$($Rule.loadbalancer)|$($Rule.name)"
    )
}

log info "Marked $($NonOwneriRules.Count) non-owner duplicate iRules"

#EndRegion

#Region Filter policies by virtual server ownership

$NonOwnerPolicies = @{}

foreach ($GroupDevices in @(
    foreach ($DeviceGroup in $Global:Bigipreportconfig.Settings.DeviceGroups.DeviceGroup) {
        Get-VerifiedHAGroups -DeviceGroup $DeviceGroup -RequiredObjects @("TrafficGroupOwners", "VirtualServers", "Policies")
    }
)) {

    $RepresentativeDevice = Get-RepresentativeDevice -GroupDevices $GroupDevices -ObjectType "unattached policies"

    $OwnerObjects = $null

    if ($RepresentativeDevice) {
        $OwnerObjects = $GroupDevices[$RepresentativeDevice]
    } else {
        log info "Unable to establish representative device for unattached policies; retaining unattached copies"
    }

    foreach ($DeviceName in $GroupDevices.Keys) {

        $DeviceObjects = $GroupDevices[$DeviceName]

        # Index policies referenced by visible local virtual servers.
        $VisiblePolicyReferences = @{}

        foreach ($VIP in $DeviceObjects.VirtualServers.Values) {
            if ($NonOwnerVirtualServers.ContainsKey(
                "$DeviceName|$($VIP.name)"
            )) {
                continue
            }

            foreach ($PolicyName in $VIP.policies) {
                if ($PolicyName) {
                    $VisiblePolicyReferences[$PolicyName] = $true
                }
            }
        }

        foreach ($Policy in $DeviceObjects.Policies.Values) {

            if ($VisiblePolicyReferences.ContainsKey($Policy.name)) {
                continue
            }

            $PolicyVIPs = @(
                $Policy.virtualservers | Where-Object { $_ }
            )

            # Attached policies: determine ownership per VIP.
            if ($PolicyVIPs.Count -gt 0) {

                $Suppress = $true

                foreach ($VIPName in $PolicyVIPs) {

                    $VirtualServer = $DeviceObjects.VirtualServers[$VIPName]

                    if (-not $VirtualServer -or
                        $VirtualServer.policies -notcontains $Policy.name -or
                        -not $NonOwnerVirtualServers.ContainsKey(
                            "$DeviceName|$VIPName"
                        )) {

                        $Suppress = $false
                        break
                    }

                    $TrafficGroup = $VirtualServer.trafficgroup
                    $Owner = $DeviceObjects.TrafficGroupOwners[$TrafficGroup]

                    if (-not $Owner -or
                        $Owner -eq $DeviceName -or
                        -not $GroupDevices.ContainsKey($Owner)) {

                        $Suppress = $false
                        break
                    }

                    $VIPOwnerObjects = $GroupDevices[$Owner]
                    $OwnerVIP = $VIPOwnerObjects.VirtualServers[$VIPName]
                    $OwnerPolicy = $VIPOwnerObjects.Policies[$Policy.name]

                    if ($VIPOwnerObjects.TrafficGroupOwners[$TrafficGroup] -ne $Owner -or
                        -not $OwnerVIP -or
                        $OwnerVIP.trafficgroup -ne $TrafficGroup -or
                        $NonOwnerVirtualServers.ContainsKey("$Owner|$VIPName") -or
                        $OwnerVIP.policies -notcontains $Policy.name -or
                        -not $OwnerPolicy -or
                        $OwnerPolicy.virtualservers -notcontains $VIPName -or
                        $OwnerPolicy.definition -cne $Policy.definition) {

                        $Suppress = $false
                        break
                    }
                }

                if ($Suppress) {
                    $NonOwnerPolicies["$DeviceName|$($Policy.name)"] = $true
                }

                continue
            }

            # Unattached policies: use the lowest-unit-ID representative.
            if (-not $RepresentativeDevice -or
                $DeviceName -eq $RepresentativeDevice) {
                continue
            }

            $OwnerPolicy = $OwnerObjects.Policies[$Policy.name]

            if (-not $OwnerPolicy -or
                ($OwnerPolicy.virtualservers -and
                 $OwnerPolicy.virtualservers.Count -gt 0) -or
                $OwnerPolicy.definition -cne $Policy.definition) {
                continue
            }

            $NonOwnerPolicies["$DeviceName|$($Policy.name)"] = $true
        }
    }
}

foreach ($Policy in $Global:Out.Policies) {
    $Policy["isNonOwnerDuplicate"] = $NonOwnerPolicies.ContainsKey(
        "$($Policy.loadbalancer)|$($Policy.name)"
    )
}

log info "Marked $($NonOwnerPolicies.Count) non-owner duplicate policies"

#EndRegion

#Region Filter duplicate data groups and certificates

$NonOwnerDataGroups = @{}
$NonOwnerCertificates = @{}

foreach ($GroupDevices in @(
    foreach ($DeviceGroup in $Global:Bigipreportconfig.Settings.DeviceGroups.DeviceGroup) {
        Get-VerifiedHAGroups -DeviceGroup $DeviceGroup -RequiredObjects @("TrafficGroupOwners", "TrafficGroupUnitIds", "DataGroups", "Certificates")
    }
)) {

    $RepresentativeDevice = Get-RepresentativeDevice -GroupDevices $GroupDevices -ObjectType "data groups and certificates"

    if (-not $RepresentativeDevice) {
        log info "Unable to establish representative device for data groups and certificates; retaining all copies"
        continue
    }

    $RepresentativeObjects = $GroupDevices[$RepresentativeDevice]

    foreach ($DeviceName in $GroupDevices.Keys) {

        if ($DeviceName -eq $RepresentativeDevice) {
            continue
        }

        $DeviceObjects = $GroupDevices[$DeviceName]

        # Data groups
        foreach ($DG in $DeviceObjects.DataGroups.Values) {

            $OwnerDG = $RepresentativeObjects.DataGroups[$DG.name]

            if (-not $OwnerDG -or
                $DG.type -cne $OwnerDG.type) {
                continue
            }

            $LocalPools = @($DG.pools | Sort-Object -CaseSensitive)
            $OwnerPools = @($OwnerDG.pools | Sort-Object -CaseSensitive)

            if (($LocalPools | ConvertTo-Json -Compress -AsArray) -cne
                ($OwnerPools | ConvertTo-Json -Compress -AsArray)) {
                continue
            }

            if (($null -eq $DG.data) -ne
                ($null -eq $OwnerDG.data)) {
                continue
            }

            $SameData = $true

            if ($null -ne $DG.data) {

                if ($DG.data.Count -ne $OwnerDG.data.Count) {
                    continue
                }

                foreach ($Key in $DG.data.Keys) {
                    if (-not $OwnerDG.data.ContainsKey($Key) -or
                        $DG.data[$Key] -cne $OwnerDG.data[$Key]) {

                        $SameData = $false
                        break
                    }
                }
            }

            if (-not $SameData) {
                continue
            }

            $NonOwnerDataGroups["$DeviceName|$($DG.name)"] = $true
        }

        # Certificates
        foreach ($Cert in $DeviceObjects.Certificates.Values) {

            $OwnerCert = $RepresentativeObjects.Certificates[$Cert.fileName]

            if (-not $OwnerCert -or
                $Cert.expirationDate -ne $OwnerCert.expirationDate -or
                $Cert.issuer -cne $OwnerCert.issuer -or
                $Cert.subjectAlternativeName -cne $OwnerCert.subjectAlternativeName) {
                continue
            }

            $SameSubject = $true

            foreach ($Field in @(
                "commonName",
                "countryName",
                "stateName",
                "localityName",
                "organizationName",
                "divisionName"
            )) {
                if ($Cert.subject.$Field -cne $OwnerCert.subject.$Field) {
                    $SameSubject = $false
                    break
                }
            }

            if ($SameSubject) {
                $NonOwnerCertificates["$DeviceName|$($Cert.fileName)"] = $true
            }
        }
    }
}

foreach ($DG in $Global:Out.DataGroups) {
    $DG["isNonOwnerDuplicate"] = $NonOwnerDataGroups.ContainsKey(
        "$($DG.loadbalancer)|$($DG.name)"
    )
}

foreach ($Cert in $Global:Out.Certificates) {
    $Cert["isNonOwnerDuplicate"] = $NonOwnerCertificates.ContainsKey(
        "$($Cert.loadbalancer)|$($Cert.fileName)"
    )
}

log info "Marked $($NonOwnerDataGroups.Count) non-owner duplicate data groups"
log info "Marked $($NonOwnerCertificates.Count) non-owner duplicate certificates"

#EndRegion

#Region report stats
$StatsMsg = "Stats:"
$StatsMsg += " G:" + $Global:DeviceGroups.Count
$StatsMsg += " LB:" + $Global:ReportObjects.Values.LoadBalancer.Count
$StatsMsg += " VS:" + $Global:Out.VirtualServers.Length
$StatsMsg += " P:" + $Global:Out.Pools.Length
$StatsMsg += " N:" + $Global:Out.Nodes.Length
$StatsMsg += " R:" + $Global:Out.iRules.Length
$StatsMsg += " POL:" + $Global:Out.Policies.Length
$StatsMsg += " DG:" + $Global:Out.DataGroups.Length
$StatsMsg += " C:" + $Global:Out.Certificates.Length
$StatsMsg += " M:" + $Global:Out.Monitors.Length
$StatsMsg += " ASM:" + $Global:Out.ASMPolicies.Length
$StatsMsg += " T:" + $($(Get-Date) - $StartTime).TotalSeconds
log success $StatsMsg
#EndRegion

#Region Write temporary files and update the report

$TemporaryFilesWritten = $false

if (-not (Write-TemporaryFiles)) {
    #Failed to write the temporary files
    log error "Failed to write temporary files, waiting 2 minutes and trying again"
    Start-Sleep 120

    if (Write-TemporaryFiles) {
        $TemporaryFilesWritten = $true
        log success "Wrote temporary files"
    } else {
        log error "Failed to write temporary files. No report has been created/updated"
    }
} else {
    $TemporaryFilesWritten = $true
    log success "Wrote temporary files"
}

if ($TemporaryFilesWritten) {
    #Had some problems with the move of the temporary files
    #Adding a sleep to allow the script to finish writing
    Start-Sleep 5

    [bool]$MovedFiles = $true

    #Move the temp files to the actual report files
    Foreach ($path in $Global:paths.Values | Sort-Object) {
        log verbose "Updating $path"
        Move-Item -Force ($path + ".tmp") $path

        if (!$?) {
            log error "Failed to update $path"
            $MovedFiles = $false
        }

        if($Global:UseBrotli) {
            Move-Item -Force ($path + ".tmp.br") "$path.br"
            if (!$?) {
                log error "Failed to update $path"
                $MovedFiles = $false
            }
        }
    }

    if ($MovedFiles) {
        log success "The report has been updated"
    }
} else {
    log error "Writing temporary files failed. No report files updated"
}
#EndRegion

# send errors if there where any
Send-Errors

if ($Global:Bigipreportconfig.Settings.LogSettings.Enabled -eq $true) {
    $LogFile = $Global:Bigipreportconfig.Settings.LogSettings.LogFilePath

    if (Test-Path $LogFile) {
        log verbose "Pruning logfile $LogFile"

        $MaximumLines = $Global:Bigipreportconfig.Settings.LogSettings.MaximumLines

        $LogContent = Get-Content $LogFile -Encoding UTF8
        $LogContent | Select-Object -Last $MaximumLines | Out-File $LogFile -Encoding UTF8
    }
}

# Done
$DoneMsg = "Done."
$DoneMsg += " T:" + $($(Get-Date) - $StartTime).TotalSeconds
log verbose $DoneMsg
