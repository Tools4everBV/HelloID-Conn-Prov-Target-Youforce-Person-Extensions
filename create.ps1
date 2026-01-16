#################################################
# HelloID-Conn-Prov-Target-Visma-Raet-Youforce-Person-Extensions-Create
# PowerShell V2
#################################################

# Extract personextensions attribute names from outputContext (not actionContext, as they have a none mapping for the create action)
$personextensionsAttributeNames = $($outputContext.Data.personextensions).PSObject.Properties.Name

# Used to connect to RAET IAM API endpoints
$Script:AuthenticationUri = "https://connect.visma.com/connect/token"
$Script:BaseUri = "https://api.youforce.com"

# Enable TLS1.2
[System.Net.ServicePointManager]::SecurityProtocol = [System.Net.ServicePointManager]::SecurityProtocol -bor [System.Net.SecurityProtocolType]::Tls12

#region functions
function Resolve-Visma-Raet-Youforce-Person-ExtensionsError {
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


function New-Visma-Raet-Youforce-Person-ExtensionsSession {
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

        Write-Verbose "Successfully created Access Token at uri '$($splatAccessTokenParams.Uri)'"
    }
    catch {
        $ex = $PSItem
        $errorMessage = Get-ErrorMessage -ErrorObject $ex

        Write-Verbose "Error at Line '$($ex.InvocationInfo.ScriptLineNumber)': $($ex.InvocationInfo.Line). Error: $($($errorMessage.VerboseErrorMessage))"
   
        throw "Error creating Access Token at uri ''$($splatAccessTokenParams.Uri)'. Please check credentials. Error Message: $($errorMessage.AuditErrorMessage)"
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
#endregion

try {
    # Initial Assignments
    $outputContext.AccountReference = 'Currently not available'

    # Validate correlation configuration
    if ($actionContext.CorrelationConfiguration.Enabled) {
        $correlationField = $actionContext.CorrelationConfiguration.AccountField
        $correlationValue = $actionContext.CorrelationConfiguration.PersonFieldValue

        if ([string]::IsNullOrEmpty($($correlationField))) {
            throw 'Correlation is enabled but not configured correctly'
        }
        if ([string]::IsNullOrEmpty($($correlationValue))) {
            throw 'Correlation is enabled but [accountFieldValue] is empty. Please make sure it is correctly mapped'
        }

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
            New-Visma-Raet-Youforce-Person-ExtensionsSession @splatRaetSession
        }

        # Correlate account
        $actionMessage = "querying person with $($correlationField) '$($correlationValue)'"
        $getPersonSplatParams = @{
            Uri             = "$($Script:BaseUri)/iam/v1.0/persons/$($correlationValue)"
            Headers         = $Script:AuthenticationHeaders
            Method          = 'GET'
            ContentType     = "application/json"
            UseBasicParsing = $true
            ErrorAction     = 'Stop'
            Verbose         = $false
        }
        $correlatedAccount = Invoke-RestMethod @getPersonSplatParams | Select-Object personCode
        Write-Verbose "Queried person with $($correlationField) '$($correlationValue)'. Result count: $(@($correlatedAccount).Count)"

        # Add all personextensions attributes with null value to avoid missing properties
        if ($null -ne $personextensionsAttributeNames) {
            $correlatedAccount | Add-Member -MemberType NoteProperty -Name "personextensions" -Value ([PSCustomObject]@{}) -Force
            foreach ($personextensionsAttributeName in $personextensionsAttributeNames) {
                $correlatedAccount.personextensions | Add-Member -MemberType NoteProperty -Name $personextensionsAttributeName -Value $null -Force
            }

            $actionMessage = "querying Youforce Person Extensions [$($personextensionsAttributeNames -Join ',')] for person with personCode '$($correlatedAccount.personCode)'"
            foreach ($personextensionsAttributeName in $personextensionsAttributeNames) {
                $actionMessage = "querying Youforce Person Extension '$personextensionsAttributeName' for person with personCode '$($correlatedAccount.personCode)'"
                try {
                    $getPersonExtensionSplatParams = @{
                        Uri             = "$($Script:BaseUri)/extensions/v1.0/iam/persons/$($correlatedAccount.personCode) $($personextensionsAttributeName)"
                        Headers         = $Script:AuthenticationHeaders
                        Method          = 'GET'
                        ContentType     = "application/json"
                        UseBasicParsing = $true
                        ErrorAction     = 'Stop'
                        Verbose         = $false
                    }
                    $getPersonExtensionResponse = Invoke-RestMethod @getPersonExtensionSplatParams
                    Write-Verbose "Queried person extension '$personextensionsAttributeName' for person with personCode '$($correlatedAccount.personCode)'. Result: $($getPersonExtensionResponse.Value)"
                    $correlatedAccount.personextensions.$personextensionsAttributeName = $getPersonExtensionResponse.Value
                }
                catch {
                    $ex = $PSItem
                    if ($ex.Exception.Response.StatusCode -eq '404') {
                        Write-Warning "No person extension '$personextensionsAttributeName' found for person with personCode '$($correlatedAccount.personCode)'"
                    }
                    else {
                        throw $ex
                    }
                }
            }
        }
    }
    else {
        throw "Correlation is not enabled. This connector only supports correlating existing accounts. Please enable and configure correlation."
    }

    # Determine action
    $actionMessage = "determining action to perform"
    if ($correlatedAccount.Count -eq 1) {
        $action = 'CorrelateAccount'
    }
    elseif ($correlatedAccount.Count -gt 1) {
        $action = 'MultipleFound'
    }
    else {
        $action = 'NotFound'
    }
    Write-Verbose "Determined action to perform: $($action)"

    # Process
    switch ($action) {
        'CorrelateAccount' {
            $actionMessage = "correlating Visma-Raet-Youforce-Person-Extensions account"
            $outputContext.PreviousData = $correlatedAccount
            $outputContext.Data = $correlatedAccount
            $outputContext.AccountReference = $correlatedAccount.personCode
            $outputContext.AccountCorrelated = $true
            $outputContext.AuditLogs.Add([PSCustomObject]@{
                    Action  = $action
                    Message = "Correlated account: [$($outputContext.AccountReference)] on field: [$($correlationField)] with value: [$($correlationValue)]"
                    IsError = $false
                })
            break
        }
        
        'MultipleFound' {
            $actionMessage = "updating account with accountReference: [$($actionContext.References.Account)]"
            throw "Multiple accounts found for person with personCode '$($actionContext.References.Account)'"
        }

        'NotFound' {
            $actionMessage = "updating account with accountReference: [$($actionContext.References.Account)]"
            throw "No account found for person with personCode '$($actionContext.References.Account)'"
        }
    }
}
catch {
    $ex = $PSItem
    if ($($ex.Exception.GetType().FullName -eq 'Microsoft.PowerShell.Commands.HttpResponseException') -or
        $($ex.Exception.GetType().FullName -eq 'System.Net.WebException')) {
        $errorObj = Resolve-Visma-Raet-Youforce-Person-ExtensionsError -ErrorObject $ex
        $warningMessage = "Error at Line '$($errorObj.ScriptLineNumber)': $($errorObj.Line). Error: $($errorObj.ErrorDetails)"
        $errorMessage = "Error $($actionMessage). Error: $($errorObj.FriendlyMessage)"
    }
    else {
        $warningMessage = "Error at Line '$($ex.InvocationInfo.ScriptLineNumber)': $($ex.InvocationInfo.Line). Error: $($ex.Exception.Message)"
        $errorMessage = "Error $($actionMessage). Error: $($ex.Exception.Message)"

    }
    Write-Warning $warningMessage

    $outputContext.AuditLogs.Add([PSCustomObject]@{
            Message = $errorMessage
            IsError = $true
        })
}
finally {
    # Check if auditLogs contains errors, if no errors are found, set success to true
    if (-not($outputContext.auditlogs.IsError -contains $true)) {
        $outputContext.success = $true
    }
}