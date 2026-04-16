#################################################
# HelloID-Conn-Prov-Target-Visma-Raet-Youforce-Person-Extensions-Import
# PowerShell V2
#################################################

# Used to connect to RAET IAM API endpoints
$Script:AuthenticationUri = "https://connect.visma.com/connect/token"
$Script:BaseUri = "https://api.youforce.com"

# Enable TLS1.2
[System.Net.ServicePointManager]::SecurityProtocol = [System.Net.ServicePointManager]::SecurityProtocol -bor [System.Net.SecurityProtocolType]::Tls12

#region functions
function Resolve-Visma-Raet-YouforceError {
    [CmdletBinding()]
    param (
        [Parameter(Mandatory)]
        [object]
        $ErrorObject
    )
    process {
        $httpErrorObj = [PSCustomObject]@{
            ScriptLineNumber = $ErrorObject.InvocationInfo.ScriptLineNumber
            Line             = $ErrorObject.InvocationInfo.Line
            ErrorDetails     = $ErrorObject.Exception.Message
            FriendlyMessage  = $ErrorObject.Exception.Message
        }
        if (-not [string]::IsNullOrEmpty($ErrorObject.ErrorDetails.Message)) {
            $httpErrorObj.ErrorDetails = $ErrorObject.ErrorDetails.Message
        }
        elseif ($ErrorObject.Exception.GetType().FullName -eq 'System.Net.WebException') {
            if ($null -ne $ErrorObject.Exception.Response) {
                $streamReaderResponse = [System.IO.StreamReader]::new($ErrorObject.Exception.Response.GetResponseStream()).ReadToEnd()
                if (-not [string]::IsNullOrEmpty($streamReaderResponse)) {
                    $httpErrorObj.ErrorDetails = $streamReaderResponse
                }
            }
        }
 
        try {
            $errorDetailsObject = ($httpErrorObj.ErrorDetails | ConvertFrom-Json)
            # First, use detail for friendly message, then title, then type
            if ($errorDetailsObject.detail) {
                $httpErrorObj.FriendlyMessage = "$($errorDetailsObject.detail) ($($errorDetailsObject.status))"
            }
            elseif ($errorDetailsObject.title) {
                $httpErrorObj.FriendlyMessage = "$($errorDetailsObject.title) ($($errorDetailsObject.status))"
            }
            elseif ($errorDetailsObject.type) {
                $httpErrorObj.FriendlyMessage = "$($errorDetailsObject.type) ($($errorDetailsObject.status))"
            }
            
            # if errors array is present, append each error message to friendly message
            if ($errorDetailsObject.errors) {
                foreach ($subError in $errorDetailsObject.errors.PSObject.Properties) {
                    $httpErrorObj.FriendlyMessage += "`n$($subError.Name): $($subError.Value -join ', ')"
                }
            }
        }
        catch {
            $httpErrorObj.FriendlyMessage = $httpErrorObj.ErrorDetails
        }

        Write-Output $httpErrorObj
    }
}

function New-Visma-Raet-YouforceSession {
    [CmdletBinding()]
    param (
        [Alias("Param1")] 
        [parameter(Mandatory = $true)]  
        [string]      
        $ClientId,

        [Alias("Param2")] 
        [parameter(Mandatory = $true)]  
        [string]
        $ClientSecret,

        [Alias("Param3")] 
        [parameter(Mandatory = $false)]  
        [string]
        $TenantId
    )

    #Check if the current token is still valid
    $accessTokenValid = Confirm-AccessTokenIsValid
    if ($true -eq $accessTokenValid) {
        return
    }

    try {
        # Set TLS to accept TLS, TLS 1.1 and TLS 1.2
        [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls -bor [Net.SecurityProtocolType]::Tls11 -bor [Net.SecurityProtocolType]::Tls12

        $authorisationBody = @{
            'grant_type'    = "client_credentials"
            'client_id'     = $ClientId
            'client_secret' = $ClientSecret
            'tenant_id'     = $TenantId
        }        
        $splatAccessTokenParams = @{
            Uri             = $Script:AuthenticationUri
            Headers         = @{'Cache-Control' = "no-cache" }
            Method          = 'POST'
            ContentType     = "application/x-www-form-urlencoded"
            Body            = $authorisationBody
            UseBasicParsing = $true
        }

        Write-Verbose "Creating Access Token at uri '$($splatAccessTokenParams.Uri)'"

        $result = Invoke-RestMethod @splatAccessTokenParams -Verbose:$false
        if ($null -eq $result.access_token) {
            throw $result
        }

        $Script:expirationTimeAccessToken = (Get-Date).AddSeconds($result.expires_in)

        $Script:AuthenticationHeaders = @{
            'Authorization' = "Bearer $($result.access_token)"
            'Accept'        = "application/json"
        }
    }
    catch {
        $PSCmdlet.ThrowTerminatingError($_)
    }
}

function Confirm-AccessTokenIsValid {
    if ($null -ne $Script:expirationTimeAccessToken) {
        if ((Get-Date) -le $Script:expirationTimeAccessToken) {
            return $true
        }
    }
    return $false
}

function Invoke-YouforceWebRequestList {
    [CmdletBinding()]
    param (
        [parameter(Mandatory = $true)]
        [string]
        $Url
    )
    
    # Set TLS to accept TLS, TLS 1.1 and TLS 1.2
    [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls -bor [Net.SecurityProtocolType]::Tls11 -bor [Net.SecurityProtocolType]::Tls12

    [System.Collections.ArrayList]$returnValue = @()
    $counter = 0
    $triesCounter = 0
    do {
        try {
            $actionMessage = "checking if access token is valid"

            $accessTokenValid = Confirm-AccessTokenIsValid

            if ($true -ne $accessTokenValid) {
                $actionMessage = "creating new access token"

                $splatRaetSession = @{
                    ClientId     = $actionContext.Configuration.clientId
                    ClientSecret = $actionContext.Configuration.clientSecret
                    TenantId     = $actionContext.Configuration.tenantId
                }
                New-Visma-Raet-YouforceSession @splatRaetSession
            }

            $retry = $false

            if ($counter -gt 0 -and $null -ne $result.nextLink) {
                $skipTakeUrl = $result.nextLink.Substring($result.nextLink.IndexOf("?"))
            }
            else {
                $skipTakeUrl = "?take=1000"
            }

            $counter++

            $actionMessage = "querying data from '$($Url + $skipTakeUrl)'. Retry: $($retry). Counter: $($counter)"

            $splatGetDataParams = @{
                Uri             = "$($Url + $skipTakeUrl)"
                Headers         = $Script:AuthenticationHeaders
                Method          = 'GET'
                ContentType     = "application/json"
                UseBasicParsing = $true
            }

            $result = Invoke-RestMethod @splatGetDataParams
            # Check both the keys "values" and "value", since Extensions endpoint returns the data in "values" instead of "value"
            if ($result.values.Count -ne 0) {
                $resultObjects = $result.values
            }
            else {
                $resultObjects = $result.value
            }

            # Check if resultObjects are an array if so, add the entire range, otherwise add the single object
            if ($resultObjects -is [array]) {
                [void]$returnValue.AddRange($resultObjects)
            }
            else {
                [void]$returnValue.Add($resultObjects)
            }

            # Wait for 0,601 seconds  - RAET IAM API allows a maximum of 100 requests a minute (https://community.visma.com/t5/Kennisbank-Youforce-API/API-Status-amp-Policy/ta-p/428099#toc-hId-339419904:~:text=3-,Spike%20arrest%20policy%20(max%20number%20of%20API%20calls%20per%20minute),100%20calls%20per%20minute,-*For%20the%20base).
            Start-Sleep -Milliseconds 601
        }
        catch {           
            $ex = $PSItem
            if ($($ex.Exception.GetType().FullName -eq 'Microsoft.PowerShell.Commands.HttpResponseException') -or
                $($ex.Exception.GetType().FullName -eq 'System.Net.WebException')) {
                $errorObj = Resolve-Visma-Raet-YouforceError -ErrorObject $ex
                $auditMessage = "Error $($actionMessage). Error: $($errorObj.FriendlyMessage)"
                $warningMessage = "Error at Line [$($errorObj.ScriptLineNumber)]: $($errorObj.Line). Error: $($errorObj.ErrorDetails)"
            }
            else {
                $auditMessage = "Error $($actionMessage). Error: $($ex.Exception.Message)"
                $warningMessage = "Error at Line [$($ex.InvocationInfo.ScriptLineNumber)]: $($ex.InvocationInfo.Line). Error: $($ex.Exception.Message)"
            }

            $maxTries = 3
            if ( ($($auditMessage) -Like "*Too Many Requests*" -or $($auditMessage) -Like "*Connection timed out*") -and $triesCounter -lt $maxTries ) {
                $triesCounter++
                $retry = $true
                $delay = 601 # Wait for 0,601 seconds  - RAET IAM API allows a maximum of 100 requests a minute (https://community.visma.com/t5/Kennisbank-Youforce-API/API-Status-amp-Policy/ta-p/428099#toc-hId-339419904:~:text=3-,Spike%20arrest%20policy%20(max%20number%20of%20API%20calls%20per%20minute),100%20calls%20per%20minute,-*For%20the%20base).
                Write-Warning "$auditMessage. Trying again in '$delay' milliseconds for a maximum of '$maxTries' tries."
                Start-Sleep -Milliseconds $delay
            }
            else {
                $retry = $false
                throw "$auditMessage"
            }
        }
    }while (-NOT[string]::IsNullOrEmpty($result.nextLink) -or $retry -eq $true)

    return $returnValue
}
#endregion

try {
    Write-Information 'Starting Visma Raet Youforce Person Extensions account import'

    # Ensure we have a valid access token
    $actionMessage = "confirming access token is valid"
    $accessTokenValid = Confirm-AccessTokenIsValid

    # Create RAET session if no valid access token is available
    if ($true -ne $accessTokenValid) {
        $actionMessage = "creating access token"
        $splatRaetSession = @{
            ClientId     = $actionContext.Configuration.clientId
            ClientSecret = $actionContext.Configuration.clientSecret
            TenantId     = $actionContext.Configuration.tenantId
        }
        New-Visma-Raet-YouforceSession @splatRaetSession
    }

    # Define properties to query for persons
    $importFields = $($actionContext.ImportFields)
    
    # Extract person extension field names (fields that start with 'personextensions.')
    $personExtensionFields = $importFields | Where-Object { $_ -like 'personextensions.*' }
    $personExtensionAttributeNames = $personExtensionFields | ForEach-Object { $_ -replace '^personextensions\.', '' }
    
    # Extract base person fields (fields that don't start with 'personextensions.')
    $personFields = @($importFields | Where-Object { $_ -notlike 'personextensions.*' })
    
    # Add mandatory fields for HelloID to query and return
    if ('personCode' -notin $personFields) { $personFields += 'personCode' }
    if ('knownAs' -notin $personFields) { $personFields += 'knownAs' }
    if ('lastName' -notin $personFields) { $personFields += 'lastName' }
    
    Write-Information "Querying person fields: [$($personFields -join ', ')]"
    if ($personExtensionAttributeNames.Count -gt 0) {
        Write-Information "Querying person extension fields: [$($personExtensionAttributeNames -join ', ')]"
    }

    # Query all persons
    $actionMessage = "querying all persons"
    $personsList = Invoke-YouforceWebRequestList -Url "$($Script:BaseUri)/iam/v1.0/persons"
    Write-Information "Successfully queried [$($personsList.Count)] persons"

    # Query all person extensions
    $personExtensionsGrouped = $null
    if ($personExtensionAttributeNames.Count -gt 0) {
        $actionMessage = "querying all person extensions"
        $personExtensionsList = Invoke-YouforceWebRequestList -Url "$($Script:BaseUri)/extensions/v1.0/iam/persons"
        
        Write-Information "Successfully queried [$($personExtensionsList.Count)] person extension records"
        
        # Group extensions by personCode for efficient lookup
        $personExtensionsGrouped = $personExtensionsList | Group-Object personCode -AsHashTable -AsString
    }

    # Step 3: Process and output all persons with extensions
    $actionMessage = "processing and exporting persons"
    $accountCount = 0
    foreach ($person in $personsList) {
        # Create a person object with only the requested fields
        $personData = [PSCustomObject]@{}
        foreach ($field in $personFields) {
            $personData | Add-Member -MemberType NoteProperty -Name $field -Value $person.$field -Force
        }
        
        # Add person extensions
        if ($personExtensionAttributeNames.Count -gt 0 -and $null -ne $personExtensionsGrouped) {
            $personData | Add-Member -MemberType NoteProperty -Name "personextensions" -Value ([PSCustomObject]@{}) -Force
            
            # Get all extensions for this person
            $personExtensions = $personExtensionsGrouped[$person.personCode]
            
            if ($null -ne $personExtensions) {
                # Filter for only the extensions we need
                foreach ($extensionAttributeName in $personExtensionAttributeNames) {
                    $extension = $personExtensions | Where-Object { $_.bo4FieldCode -eq $extensionAttributeName } | Select-Object -First 1
                    if ($null -ne $extension) {
                        $personData.personextensions | Add-Member -MemberType NoteProperty -Name $extensionAttributeName -Value $extension.value -Force
                    }
                    else {
                        $personData.personextensions | Add-Member -MemberType NoteProperty -Name $extensionAttributeName -Value $null -Force
                    }
                }
            }
            else {
                # No extensions found for this person, set all to null
                foreach ($extensionAttributeName in $personExtensionAttributeNames) {
                    $personData.personextensions | Add-Member -MemberType NoteProperty -Name $extensionAttributeName -Value $null -Force
                }
            }
        }
        
        # Make sure the DisplayName has a value
        $displayName = "$($person.knownAs) $($person.lastName)".Trim()
        if ([string]::IsNullOrEmpty($displayName)) {
            $displayName = $person.personCode
        }
        # Limit to 100 characters
        if ($displayName.Length -gt 100) {
            $displayName = $displayName.Substring(0, 100)
        }
        
        # Make sure the UserName has a value
        $userName = $person.personCode
        if ([string]::IsNullOrEmpty($userName)) {
            $userName = $person.personCode
        }
        # Limit to 100 characters
        if ($userName.Length -gt 100) {
            $userName = $userName.Substring(0, 100)
        }
        
        # Return the result
        Write-Output @{
            AccountReference = $person.personCode
            DisplayName      = $displayName
            UserName         = $userName
            Enabled          = $true  # Youforce person extensions doesn't have an enabled field
            Data             = $personData
        }
        
        $accountCount++
    }

    Write-Information "Successfully processed [$accountCount] accounts"
}
catch {
    $ex = $PSItem
    if ($($ex.Exception.GetType().FullName -eq 'Microsoft.PowerShell.Commands.HttpResponseException') -or
        $($ex.Exception.GetType().FullName -eq 'System.Net.WebException')) {
        $errorObj = Resolve-Visma-Raet-YouforceError -ErrorObject $ex
        $auditMessage = "Error $($actionMessage). Error: $($errorObj.FriendlyMessage)"
        $warningMessage = "Error at Line [$($errorObj.ScriptLineNumber)]: $($errorObj.Line). Error: $($errorObj.ErrorDetails)"
    }
    else {
        $auditMessage = "Error $($actionMessage). Error: $($ex.Exception.Message)"
        $warningMessage = "Error at Line [$($ex.InvocationInfo.ScriptLineNumber)]: $($ex.InvocationInfo.Line). Error: $($ex.Exception.Message)"
    }
    Write-Warning $warningMessage
    Write-Error $auditMessage
}