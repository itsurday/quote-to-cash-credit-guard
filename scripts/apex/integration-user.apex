// Creates the API-only integration user and everything it needs. Safe to run again.
// Anonymous Apex, run by scripts/setup.sh as the org admin.
String orgId = UserInfo.getOrganizationId().toLowerCase();
String username = 'ar.integration.' + orgId + '@qtc-guard.example.com';

List<User> found = [SELECT Id, IsActive FROM User WHERE Username = :username];
User integration;
if (found.isEmpty()) {
    integration = new User(
        Username = username,
        LastName = 'AR Integration',
        Alias = 'arintg',
        Email = 'noreply@example.com',
        ProfileId = [SELECT Id FROM Profile WHERE Name = 'Minimum Access - API Only Integrations']
        .Id,
        TimeZoneSidKey = 'America/Chicago',
        LocaleSidKey = 'en_US',
        LanguageLocaleKey = 'en_US',
        EmailEncodingKey = 'UTF-8'
    );
    insert integration;
} else {
    integration = found[0];
    if (!integration.IsActive) {
        integration.IsActive = true;
        update integration;
    }
}

// The licence must come first: the integration licence has no object access without it.
Id licenseId = [
    SELECT Id
    FROM PermissionSetLicense
    WHERE DeveloperName = 'SalesforceAPIIntegrationPsl'
]
.Id;
if (
    [
        SELECT COUNT()
        FROM PermissionSetLicenseAssign
        WHERE AssigneeId = :integration.Id AND PermissionSetLicenseId = :licenseId
    ] == 0
) {
    insert new PermissionSetLicenseAssign(
        AssigneeId = integration.Id,
        PermissionSetLicenseId = licenseId
    );
}

Id permissionSetId = [SELECT Id FROM PermissionSet WHERE Name = 'AR_Integration'].Id;
if (
    [
        SELECT COUNT()
        FROM PermissionSetAssignment
        WHERE AssigneeId = :integration.Id AND PermissionSetId = :permissionSetId
    ] == 0
) {
    insert new PermissionSetAssignment(
        AssigneeId = integration.Id,
        PermissionSetId = permissionSetId
    );
}

// The group receives AR customer accounts through a sharing rule.
Id groupId = [
    SELECT Id
    FROM Group
    WHERE DeveloperName = 'AR_Integration_Access' AND Type = 'Regular'
]
.Id;
if (
    [
        SELECT COUNT()
        FROM GroupMember
        WHERE GroupId = :groupId AND UserOrGroupId = :integration.Id
    ] == 0
) {
    insert new GroupMember(GroupId = groupId, UserOrGroupId = integration.Id);
}
