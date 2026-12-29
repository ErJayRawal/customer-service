param(
    [string]$CustomerServiceUrl = "http://localhost:8090",
    [string]$KeycloakUrl = "http://localhost:8180",
    [string]$Namespace = "identity",
    [string]$CustomerServiceNamespace = "customer-service"
)

$ErrorActionPreference = "Stop"
$script:assertionCount = 0

function Invoke-Api {
    param(
        [string]$Name,
        [string]$Method,
        [string]$Path,
        [string]$Token,
        [object]$Body,
        [int]$ExpectedStatus,
        [switch]$Quiet
    )

    $headers = @{}
    if ($Token) {
        $headers.Authorization = "Bearer $Token"
    }

    $request = @{
        Uri = "$CustomerServiceUrl$Path"
        Method = $Method
        Headers = $headers
        UseBasicParsing = $true
        TimeoutSec = 30
    }
    if ($null -ne $Body) {
        $request.ContentType = "application/json"
        $request.Body = if ($Body -is [string]) { $Body } else { $Body | ConvertTo-Json -Depth 10 -Compress }
    }

    $content = $null
    try {
        $response = Invoke-WebRequest @request
        $status = [int]$response.StatusCode
        $content = $response.Content
    }
    catch {
        $errorResponse = $_.Exception.Response
        if ($null -eq $errorResponse) {
            throw
        }
        $status = [int]$errorResponse.StatusCode
        $stream = $errorResponse.GetResponseStream()
        if ($stream) {
            $reader = New-Object System.IO.StreamReader($stream)
            $content = $reader.ReadToEnd()
            $reader.Dispose()
        }
    }

    $json = $null
    if (-not [string]::IsNullOrWhiteSpace($content)) {
        try {
            $json = $content | ConvertFrom-Json
        }
        catch {
            $json = $null
        }
    }
    if ($status -ne $ExpectedStatus) {
        throw "$Name expected HTTP $ExpectedStatus but received HTTP $status. Response: $content"
    }
    $script:assertionCount++
    if (-not $Quiet) {
        Write-Host "PASS $Name : HTTP $status"
    }
    return [pscustomobject]@{ Status = $status; Json = $json; Content = $content }
}

function Assert-True {
    param([string]$Name, [bool]$Condition)
    if (-not $Condition) {
        throw "$Name failed."
    }
    $script:assertionCount++
    Write-Host "PASS $Name"
}

function ConvertFrom-JwtPayload {
    param([string]$Token)
    $payload = $Token.Split(".")[1].Replace("-", "+").Replace("_", "/")
    switch ($payload.Length % 4) {
        2 { $payload += "==" }
        3 { $payload += "=" }
    }
    return ConvertFrom-Json ([Text.Encoding]::UTF8.GetString([Convert]::FromBase64String($payload)))
}

function New-TestUser {
    param([string]$Realm, [string]$Username, [string]$Password, [hashtable]$Headers)

    $testUser = @{
        username = $Username
        enabled = $true
        emailVerified = $true
        firstName = "Customer"
        lastName = "Smoke"
        email = "$Username@example.invalid"
        requiredActions = @()
    } | ConvertTo-Json
    Invoke-RestMethod `
        -Method Post `
        -Uri "$KeycloakUrl/admin/realms/$Realm/users" `
        -Headers $Headers `
        -ContentType "application/json" `
        -Body $testUser | Out-Null

    $user = (Invoke-RestMethod `
        -Uri "$KeycloakUrl/admin/realms/$Realm/users?username=$Username&exact=true" `
        -Headers $Headers)[0]
    if (-not $user.id) {
        throw "Keycloak did not return the temporary test user."
    }

    $credential = @{
        type = "password"
        value = $Password
        temporary = $false
    } | ConvertTo-Json
    Invoke-RestMethod `
        -Method Put `
        -Uri "$KeycloakUrl/admin/realms/$Realm/users/$($user.id)/reset-password" `
        -Headers $Headers `
        -ContentType "application/json" `
        -Body $credential | Out-Null
    return $user.id
}

$createdUserIds = [System.Collections.Generic.List[string]]::new()
$createdSubjects = [System.Collections.Generic.List[string]]::new()
$createdClientId = $null
$adminPassword = $null
$testPassword = $null
$failure = $null
$cleanupFailures = [System.Collections.Generic.List[string]]::new()

try {
    $secretJson = kubectl get secret keycloak-admin-credentials --namespace $Namespace -o json
    if ($LASTEXITCODE -ne 0) {
        throw "Unable to read the local Keycloak admin Secret in namespace '$Namespace'."
    }
    $encodedAdminPassword = ($secretJson | ConvertFrom-Json).data.password
    if (-not $encodedAdminPassword) {
        throw "The local Keycloak admin Secret does not contain its expected password key."
    }
    $adminPassword = [Text.Encoding]::UTF8.GetString([Convert]::FromBase64String($encodedAdminPassword))
    $adminTokenResponse = Invoke-RestMethod `
        -Method Post `
        -Uri "$KeycloakUrl/realms/master/protocol/openid-connect/token" `
        -ContentType "application/x-www-form-urlencoded" `
        -Body @{
            grant_type = "password"
            client_id = "admin-cli"
            username = "admin"
            password = $adminPassword
        }
    $adminHeaders = @{ Authorization = "Bearer $($adminTokenResponse.access_token)" }

    $suffix = [Guid]::NewGuid().ToString("N")
    $username = "customer-smoke-$suffix"
    $otherUsername = "customer-smoke-other-$suffix"
    $testPasswordBytes = New-Object byte[] 32
    [System.Security.Cryptography.RandomNumberGenerator]::Create().GetBytes($testPasswordBytes)
    $testPassword = [Convert]::ToBase64String($testPasswordBytes)
    $realm = "orders"

    $negativeClient = @{
        clientId = "customer-smoke-negative-$suffix"
        enabled = $true
        publicClient = $true
        standardFlowEnabled = $false
        directAccessGrantsEnabled = $true
        serviceAccountsEnabled = $false
    } | ConvertTo-Json
    Invoke-RestMethod `
        -Method Post `
        -Uri "$KeycloakUrl/admin/realms/$realm/clients" `
        -Headers $adminHeaders `
        -ContentType "application/json" `
        -Body $negativeClient | Out-Null
    $negativeClientId = (Invoke-RestMethod `
        -Uri "$KeycloakUrl/admin/realms/$realm/clients?clientId=customer-smoke-negative-$suffix" `
        -Headers $adminHeaders)[0].id
    if (-not $negativeClientId) {
        throw "Keycloak did not return the temporary negative-test client."
    }
    $createdClientId = $negativeClientId

    $createdUserIds.Add((New-TestUser $realm $username $testPassword $adminHeaders))
    $createdUserIds.Add((New-TestUser $realm $otherUsername $testPassword $adminHeaders))

    $tokenResponse = Invoke-RestMethod `
        -Method Post `
        -Uri "$KeycloakUrl/realms/$realm/protocol/openid-connect/token" `
        -ContentType "application/x-www-form-urlencoded" `
        -Body @{
            grant_type = "password"
            client_id = "order-service-local"
            username = $username
            password = $testPassword
            scope = "openid"
        }
    $token = $tokenResponse.access_token
    $claims = ConvertFrom-JwtPayload $token
    if (@($claims.aud) -notcontains "customer-service") {
        throw "The local test token does not have the customer-service audience."
    }
    if ($claims.iss -ne "$KeycloakUrl/realms/$realm" -or [string]::IsNullOrWhiteSpace($claims.sub)) {
        throw "The local test token has an unexpected issuer or no subject."
    }
    $createdSubjects.Add($claims.sub)

    $otherTokenResponse = Invoke-RestMethod `
        -Method Post `
        -Uri "$KeycloakUrl/realms/$realm/protocol/openid-connect/token" `
        -ContentType "application/x-www-form-urlencoded" `
        -Body @{
            grant_type = "password"
            client_id = "order-service-local"
            username = $otherUsername
            password = $testPassword
            scope = "openid"
        }
    $otherToken = $otherTokenResponse.access_token
    $otherClaims = ConvertFrom-JwtPayload $otherToken
    $createdSubjects.Add($otherClaims.sub)

    $wrongAudienceTokenResponse = Invoke-RestMethod `
        -Method Post `
        -Uri "$KeycloakUrl/realms/$realm/protocol/openid-connect/token" `
        -ContentType "application/x-www-form-urlencoded" `
        -Body @{
            grant_type = "password"
            client_id = "customer-smoke-negative-$suffix"
            username = $username
            password = $testPassword
            scope = "openid"
        }
    $wrongAudienceToken = $wrongAudienceTokenResponse.access_token
    Assert-True "Negative-test token excludes customer-service audience" `
        (@((ConvertFrom-JwtPayload $wrongAudienceToken).aud) -notcontains "customer-service")

    $profilePath = "/api/v1/customers/me"
    $addressesPath = "/api/v1/customers/me/addresses"
    Invoke-Api "Unauthenticated profile request" "GET" $profilePath $null $null 401 | Out-Null

    $tokenParts = $token.Split(".")
    $signature = $tokenParts[2]
    $replacement = if ($signature.EndsWith("A")) { "B" } else { "A" }
    $badSignature = "$($tokenParts[0]).$($tokenParts[1]).$($signature.Substring(0, $signature.Length - 1))$replacement"
    Invoke-Api "Modified token signature" "GET" $profilePath $badSignature $null 401 | Out-Null
    Invoke-Api "Valid token with wrong audience" "GET" $profilePath $wrongAudienceToken $null 401 | Out-Null

    Invoke-Api "Profile GET before profile creation" "GET" $profilePath $token $null 404 | Out-Null
    Invoke-Api "Address list before profile creation" "GET" $addressesPath $token $null 404 | Out-Null
    $addressBeforeProfile = @{
        recipientName = "Test User"
        addressLine1 = "1 Smoke Street"
        locality = "Test City"
        postalCode = "12345"
        countryCode = "US"
        defaultAddress = $false
    }
    Invoke-Api "Address create before profile creation" "POST" $addressesPath $token $addressBeforeProfile 404 | Out-Null

    $profile = Invoke-Api "Create profile" "PUT" $profilePath $token @{
        fullName = "  Smoke Test Customer  "
        email = "customer-$suffix@example.invalid"
    } 201
    Assert-True "Profile creation trims name and returns customer UUID" `
        ($profile.Json.fullName -eq "Smoke Test Customer" -and $profile.Json.customerId)
    Invoke-Api "Profile invalid email rejected" "PUT" $profilePath $token @{
        fullName = "Smoke Test Customer"
        email = "invalid-email"
    } 400 | Out-Null
    Invoke-Api "Profile required fields validated" "PUT" $profilePath $token @{
        fullName = ""
        email = "customer-$suffix@example.invalid"
    } 400 | Out-Null
    Invoke-Api "Update existing profile" "PUT" $profilePath $token @{
        fullName = "Updated Smoke Customer"
        email = "updated-$suffix@example.invalid"
    } 200 | Out-Null
    Invoke-Api "Read existing profile" "GET" $profilePath $token $null 200 | Out-Null

    Invoke-Api "Create second customer profile" "PUT" $profilePath $otherToken @{
        fullName = "Other Smoke Customer"
        email = "other-$suffix@example.invalid"
    } 201 | Out-Null
    $emptyOtherAddresses = Invoke-Api "Other customer's empty address list" "GET" $addressesPath $otherToken $null 200
    Assert-True "Address lists are isolated between customers" ($emptyOtherAddresses.Json.Count -eq 0)

    $firstAddress = Invoke-Api "Create first address (implicit default)" "POST" $addressesPath $token @{
        label = "Home"
        recipientName = "Smoke Customer"
        addressLine1 = " 12 Main Street "
        addressLine2 = " Apt 5 "
        locality = "Test City"
        administrativeArea = "Test State"
        postalCode = "12345"
        countryCode = "us"
        phoneNumber = "+1 (555) 123-4567"
        defaultAddress = $false
    } 201
    Assert-True "First address becomes default and normalized values are returned" `
        ($firstAddress.Json.defaultAddress -and $firstAddress.Json.addressLine1 -eq "12 Main Street" `
         -and $firstAddress.Json.addressLine2 -eq "Apt 5" -and $firstAddress.Json.countryCode -eq "US")

    $secondAddress = Invoke-Api "Create second explicit default address" "POST" $addressesPath $token @{
        label = "Office"
        recipientName = "Smoke Customer"
        addressLine1 = "34 Market Street"
        locality = "Test City"
        postalCode = "12345"
        countryCode = "GB"
        defaultAddress = $true
    } 201
    Assert-True "New explicit default replaces the previous default" ($secondAddress.Json.defaultAddress)

    $addressList = Invoke-Api "List saved addresses" "GET" $addressesPath $token $null 200
    Assert-True "Default address sorts first" `
        ($addressList.Json.Count -eq 2 -and $addressList.Json[0].id -eq $secondAddress.Json.id)

    $updatedAddress = Invoke-Api "Update owned address and preserve default" "PUT" `
        "$addressesPath/$($secondAddress.Json.id)" $token @{
            label = "Office"
            recipientName = "Smoke Customer"
            addressLine1 = " 35 Market Road "
            locality = "Test City"
            postalCode = "12345"
            countryCode = "GB"
            defaultAddress = $false
        } 200
    Assert-True "Updating a default with defaultAddress=false preserves its default status" `
        ($updatedAddress.Json.defaultAddress -and $updatedAddress.Json.addressLine1 -eq "35 Market Road")

    Invoke-Api "Invalid ISO country code rejected" "POST" $addressesPath $token @{
        recipientName = "Smoke Customer"
        addressLine1 = "1 Invalid Road"
        locality = "Test City"
        postalCode = "12345"
        countryCode = "ZZ"
        defaultAddress = $false
    } 400 | Out-Null
    Invoke-Api "Missing required address fields rejected" "POST" $addressesPath $token @{
        recipientName = ""
        addressLine1 = ""
        locality = ""
        postalCode = ""
        countryCode = "US"
    } 400 | Out-Null
    Invoke-Api "Invalid phone number rejected" "PUT" "$addressesPath/$($firstAddress.Json.id)" $token @{
        recipientName = "Smoke Customer"
        addressLine1 = "1 Invalid Road"
        locality = "Test City"
        postalCode = "12345"
        countryCode = "US"
        phoneNumber = "not-a-phone"
        defaultAddress = $false
    } 400 | Out-Null
    Invoke-Api "Malformed JSON rejected" "POST" $addressesPath $token '{"recipientName":' 400 | Out-Null

    Invoke-Api "Another customer cannot update address" "PUT" `
        "$addressesPath/$($firstAddress.Json.id)" $otherToken $addressBeforeProfile 404 | Out-Null
    Invoke-Api "Another customer cannot delete address" "DELETE" `
        "$addressesPath/$($firstAddress.Json.id)" $otherToken $null 404 | Out-Null
    $missingId = [Guid]::NewGuid().ToString()
    Invoke-Api "Update unknown address" "PUT" "$addressesPath/$missingId" $token $addressBeforeProfile 404 | Out-Null
    Invoke-Api "Delete unknown address" "DELETE" "$addressesPath/$missingId" $token $null 404 | Out-Null
    Invoke-Api "Malformed address UUID rejected" "DELETE" "$addressesPath/not-a-uuid" $token $null 404 | Out-Null

    Invoke-Api "Delete default promotes remaining address" "DELETE" `
        "$addressesPath/$($secondAddress.Json.id)" $token $null 204 | Out-Null
    $promotedList = Invoke-Api "Read promoted default address" "GET" $addressesPath $token $null 200
    Assert-True "Oldest remaining address is promoted" `
        ($promotedList.Json.Count -eq 1 -and $promotedList.Json[0].id -eq $firstAddress.Json.id `
         -and $promotedList.Json[0].defaultAddress)
    Invoke-Api "Delete final address" "DELETE" "$addressesPath/$($firstAddress.Json.id)" $token $null 204 | Out-Null
    $emptyAddresses = Invoke-Api "Read empty address book" "GET" $addressesPath $token $null 200
    Assert-True "Address book is empty after deleting all saved addresses" ($emptyAddresses.Json.Count -eq 0)

    for ($index = 1; $index -le 50; $index++) {
        $created = Invoke-Api "Address limit setup" "POST" $addressesPath $token @{
            recipientName = "Smoke Customer"
            addressLine1 = "$index Limit Road"
            locality = "Test City"
            postalCode = "12345"
            countryCode = "US"
            defaultAddress = $false
        } 201 -Quiet
    }
    $atLimit = Invoke-Api "List at address limit" "GET" $addressesPath $token $null 200
    Assert-True "Exactly 50 addresses can be saved" ($atLimit.Json.Count -eq 50)
    Invoke-Api "51st address rejected" "POST" $addressesPath $token $addressBeforeProfile 409 | Out-Null

    $openApi = Invoke-WebRequest -Uri "$CustomerServiceUrl/q/openapi?format=json" -UseBasicParsing -TimeoutSec 30
    $openApiDocument = $openApi.Content | ConvertFrom-Json
    Assert-True "OpenAPI documents all customer and address routes" `
        ($openApiDocument.paths.'/api/v1/customers/me' -and `
         $openApiDocument.paths.'/api/v1/customers/me/addresses' -and `
         $openApiDocument.paths.'/api/v1/customers/me/addresses/{addressId}' -and `
         $openApiDocument.components.securitySchemes.BearerAuth)
    Write-Host "Verified endpoint coverage: profile GET/PUT, address GET/POST/PUT/DELETE, validation, ownership, authentication, defaults, and 50-address limit."
}
catch {
    $failure = $_
}
finally {
    if ($createdSubjects.Count -gt 0) {
        $subjectSql = ($createdSubjects | ForEach-Object { "'" + $_.Replace("'", "''") + "'" }) -join ","
        $cleanupSql = @"
BEGIN;
CREATE TEMP TABLE smoke_customer_ids ON COMMIT DROP AS
SELECT customer_id
FROM customer_identities
WHERE issuer = 'http://localhost:8180/realms/orders'
  AND subject IN ($subjectSql);
DELETE FROM customer_addresses
WHERE customer_id IN (SELECT customer_id FROM smoke_customer_ids);
DELETE FROM customer_identities
WHERE customer_id IN (SELECT customer_id FROM smoke_customer_ids);
DELETE FROM customers
WHERE id IN (SELECT customer_id FROM smoke_customer_ids);
COMMIT;
"@
        $cleanupSql | kubectl exec -i customer-postgres-0 --namespace $CustomerServiceNamespace -- `
            psql -U customer_service -d customers -v ON_ERROR_STOP=1 | Out-Null
        if ($LASTEXITCODE -ne 0) {
            $cleanupFailures.Add("Failed to remove temporary customer records from PostgreSQL.")
        }
    }

    foreach ($userId in $createdUserIds) {
        try {
            Invoke-RestMethod `
                -Method Delete `
                -Uri "$KeycloakUrl/admin/realms/orders/users/$userId" `
                -Headers $adminHeaders | Out-Null
        }
        catch {
            $cleanupFailures.Add("Failed to remove temporary Keycloak user '$userId'.")
        }
    }
    if ($createdClientId) {
        try {
            Invoke-RestMethod `
                -Method Delete `
                -Uri "$KeycloakUrl/admin/realms/orders/clients/$createdClientId" `
                -Headers $adminHeaders | Out-Null
        }
        catch {
            $cleanupFailures.Add("Failed to remove temporary Keycloak client '$createdClientId'.")
        }
    }
    $adminPassword = $null
    $testPassword = $null
    $token = $null
    $otherToken = $null
}

if ($failure) {
    if ($cleanupFailures.Count -gt 0) {
        throw "$($failure.Exception.Message) Cleanup errors: $($cleanupFailures -join '; ')"
    }
    throw $failure
}
if ($cleanupFailures.Count -gt 0) {
    throw "Customer Service smoke tests completed, but cleanup failed: $($cleanupFailures -join '; ')"
}
Write-Host "Customer Service OIDC smoke tests passed: $script:assertionCount assertions. Temporary Keycloak users, client, and customer data were removed."
