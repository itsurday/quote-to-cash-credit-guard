/**
 * Who can see and change what (docs/security.md). Each persona holds only the permission set under
 * test, and reads or writes in user mode, so a missing or an extra grant fails a test. Fixtures
 * say `as system`: at this API version Apex runs in user mode unless told otherwise.
 */
@IsTest
private class SecurityModelTest {
    // The Platform profile serves personas that need no Case access, because a scratch org has few
    // full Salesforce licences.
    private static final String PLATFORM_PROFILE = 'Standard Platform User';
    private static final String SALESFORCE_PROFILE = 'Minimum Access - Salesforce';

    private enum Change {
        UPDATE_RECORD,
        DELETE_RECORD
    }

    @IsTest
    static void repReadsCreditFieldsOnOwnAccount() {
        User rep = persona(PLATFORM_PROFILE, 'Sales_Rep_Credit_Read', null);
        Account owned = customer('C-100', rep.Id);

        System.runAs(rep) {
            Account seen = [
                SELECT Credit_Status__c, Past_Due_Amount__c, Credit_Hold__c
                FROM Account
                WHERE Id = :owned.Id
                WITH USER_MODE
            ];
            Assert.areEqual('Watch', seen.Credit_Status__c);
        }
    }

    @IsTest
    static void repCannotEditAnyCreditField() {
        User rep = persona(PLATFORM_PROFILE, 'Sales_Rep_Credit_Read', null);
        Account owned = customer('C-101', rep.Id);
        List<Account> changes = new List<Account>{
            new Account(Id = owned.Id, Credit_Status__c = 'Good'),
            new Account(Id = owned.Id, Past_Due_Amount__c = 0),
            new Account(Id = owned.Id, Credit_Hold__c = true)
        };

        System.runAs(rep) {
            for (Account edit : changes) {
                assertRefused(edit, Change.UPDATE_RECORD);
            }
        }
    }

    @IsTest
    static void repCannotSeeAnotherOwnersAccount() {
        User rep = persona(PLATFORM_PROFILE, 'Sales_Rep_Credit_Read', null);
        Account other = customer('C-102', UserInfo.getUserId());

        System.runAs(rep) {
            List<Account> seen = [SELECT Id FROM Account WHERE Id = :other.Id WITH USER_MODE];
            Assert.areEqual(0, seen.size(), 'Account sharing is Private');
        }
    }

    @IsTest
    static void userWithoutAPermissionSetGetsAnErrorNotData() {
        User nobody = persona(PLATFORM_PROFILE, null, null);

        System.runAs(nobody) {
            try {
                List<Account> seen = [SELECT Credit_Status__c FROM Account WITH USER_MODE];
                Assert.fail('Expected a field access error, got ' + seen.size() + ' rows');
            } catch (QueryException expected) {
                Assert.isTrue(
                    expected.getMessage().contains('Credit_Status__c'),
                    expected.getMessage()
                );
            }
        }
    }

    @IsTest
    static void integrationUpdatesCreditFieldsOfACustomerItDoesNotOwn() {
        User integration = persona(PLATFORM_PROFILE, 'AR_Integration', 'AR_Integration_Access');
        Account other = customer('C-103', UserInfo.getUserId());
        share(other, 'AR_Integration_Access', 'Edit');

        System.runAs(integration) {
            update as user new Account(
                Id = other.Id,
                Credit_Status__c = 'Hold',
                Past_Due_Amount__c = 12000,
                Credit_Hold__c = true
            );
        }

        Assert.areEqual(
            'Hold',
            [SELECT Credit_Status__c FROM Account WHERE Id = :other.Id WITH SYSTEM_MODE]
            .Credit_Status__c
        );
    }

    @IsTest
    static void integrationCannotChangeTheCustomerKey() {
        User integration = persona(PLATFORM_PROFILE, 'AR_Integration', 'AR_Integration_Access');
        Account other = customer('C-104', UserInfo.getUserId());
        share(other, 'AR_Integration_Access', 'Edit');

        System.runAs(integration) {
            assertRefused(
                new Account(Id = other.Id, AR_Customer_Id__c = 'C-999'),
                Change.UPDATE_RECORD
            );
        }
    }

    @IsTest
    static void integrationCannotRenameOrTransferACustomer() {
        User integration = persona(PLATFORM_PROFILE, 'AR_Integration', 'AR_Integration_Access');
        Account other = customer('C-109', UserInfo.getUserId());
        share(other, 'AR_Integration_Access', 'Edit');

        System.runAs(integration) {
            assertRefused(new Account(Id = other.Id, Name = 'Renamed'), Change.UPDATE_RECORD);
            assertRefused(
                new Account(Id = other.Id, OwnerId = integration.Id),
                Change.UPDATE_RECORD
            );
        }
    }

    @IsTest
    static void integrationWritesEventsAndInvoicesButCannotDeleteThem() {
        User integration = persona(PLATFORM_PROFILE, 'AR_Integration', 'AR_Integration_Access');
        Account other = customer('C-105', UserInfo.getUserId());
        share(other, 'AR_Integration_Access', 'Edit');

        System.runAs(integration) {
            AR_Event__c received = event('evt-1');
            insert as user received;
            received.Status__c = 'APPLIED';
            update as user received;

            Invoice__c invoice = invoiceFor(other.Id, 'INV-105');
            insert as user invoice;
            invoice.Last_Sequence__c = 2;
            update as user invoice;

            assertRefused(received, Change.DELETE_RECORD);
            assertRefused(invoice, Change.DELETE_RECORD);
        }
    }

    @IsTest
    static void collectionsAgentReadsCreditDataButChangesNothing() {
        assertReadOnly(
            SALESFORCE_PROFILE,
            'Collections_Agent',
            'Collections_Account_Access',
            'C-106'
        );
    }

    @IsTest
    static void financeApproverReadsCreditDataButChangesNothing() {
        // Reading quotes needs a licence that has them.
        assertReadOnly(SALESFORCE_PROFILE, 'Finance_Approver', 'Finance_Account_Access', 'C-107');
    }

    @IsTest
    static void noProjectPermissionSetHasViewAllOrModifyAll() {
        List<String> names = new List<String>{
            'AR_Admin',
            'AR_Integration',
            'Collections_Agent',
            'Finance_Approver',
            'Sales_Rep_Credit_Read'
        };

        Assert.areEqual(5, [SELECT COUNT() FROM PermissionSet WHERE Name IN :names]);
        Assert.areEqual(
            0,
            [
                SELECT COUNT()
                FROM ObjectPermissions
                WHERE
                    Parent.Name IN :names
                    AND (PermissionsViewAllRecords = TRUE
                    OR PermissionsModifyAllRecords = TRUE)
            ]
        );
        Assert.areEqual(
            0,
            [
                SELECT COUNT()
                FROM PermissionSet
                WHERE
                    Name IN :names
                    AND (PermissionsViewAllData = TRUE
                    OR PermissionsModifyAllData = TRUE)
            ]
        );
    }

    @IsTest
    static void duplicateExternalKeysAreRefusedByTheDatabase() {
        Account first = customer('C-108', UserInfo.getUserId());
        insert as system event('evt-dup');
        insert as system invoiceFor(first.Id, 'INV-108');

        assertDuplicate(new Account(Name = 'Synthetic Buyer 2', AR_Customer_Id__c = 'C-108'));
        assertDuplicate(event('evt-dup'));
        assertDuplicate(invoiceFor(first.Id, 'INV-108'));
    }

    @IsTest
    static void theDefaultCreditPolicyIsOrdered() {
        Credit_Policy__mdt policy = Credit_Policy__mdt.getInstance('Default');

        Assert.isNotNull(policy);
        Assert.isTrue(policy.Watch_Past_Due_Amount__c > 0);
        Assert.isTrue(policy.Hold_Past_Due_Amount__c > policy.Watch_Past_Due_Amount__c);
        Assert.isTrue(policy.Max_Discount_Percent__c > 0 && policy.Max_Discount_Percent__c < 100);
    }

    private static void assertReadOnly(
        String profileName,
        String permissionSet,
        String groupName,
        String customerId
    ) {
        User viewer = persona(profileName, permissionSet, groupName);
        Account other = customer(customerId, UserInfo.getUserId());
        share(other, groupName, 'Read');
        Invoice__c invoice = invoiceFor(other.Id, 'INV-' + customerId);
        insert as system invoice;

        System.runAs(viewer) {
            Account account = [
                SELECT Credit_Status__c
                FROM Account
                WHERE Id = :other.Id
                WITH USER_MODE
            ];
            Assert.areEqual('Watch', account.Credit_Status__c);
            Invoice__c seen = [
                SELECT Open_Balance__c
                FROM Invoice__c
                WHERE Id = :invoice.Id
                WITH USER_MODE
            ];
            Assert.areEqual(500, seen.Open_Balance__c);

            assertRefused(
                new Account(Id = other.Id, Credit_Status__c = 'Good'),
                Change.UPDATE_RECORD
            );
            assertRefused(
                new Invoice__c(Id = invoice.Id, Open_Balance__c = 0),
                Change.UPDATE_RECORD
            );
        }
    }

    private static void assertRefused(SObject record, Change kind) {
        Boolean refused = false;
        try {
            if (kind == Change.DELETE_RECORD) {
                delete as user record;
            } else {
                update as user record;
            }
        } catch (DmlException expected) {
            refused = true;
        } catch (SecurityException expected) {
            refused = true;
        } catch (TypeException expected) {
            // Raised when the object permission itself is missing.
            refused = expected.getMessage().contains('not allowed');
        }
        Assert.isTrue(refused, 'The platform allowed ' + kind + ' on ' + record);
    }

    private static void assertDuplicate(SObject record) {
        Database.SaveResult result = Database.insert(record, false, AccessLevel.SYSTEM_MODE);
        Assert.isFalse(result.isSuccess(), 'A duplicate key was accepted: ' + record);
        Assert.areEqual(StatusCode.DUPLICATE_VALUE, result.getErrors()[0].getStatusCode());
    }

    private static User persona(String profileName, String permissionSet, String groupName) {
        User person = new User(
            Alias = 'persona',
            Email = 'persona@example.com',
            LastName = 'Persona',
            Username = 'persona.' + Crypto.getRandomLong() + '@qtc-guard.example.com',
            ProfileId = [SELECT Id FROM Profile WHERE Name = :profileName]
            .Id,
            TimeZoneSidKey = 'America/Chicago',
            LocaleSidKey = 'en_US',
            LanguageLocaleKey = 'en_US',
            EmailEncodingKey = 'UTF-8'
        );
        // Users, assignments and memberships are setup objects: keep them in their own context.
        System.runAs(new User(Id = UserInfo.getUserId())) {
            insert person;
            if (permissionSet != null) {
                assign(person.Id, permissionSet);
            }
            if (groupName != null) {
                insert new GroupMember(GroupId = groupId(groupName), UserOrGroupId = person.Id);
            }
        }
        return person;
    }

    // Criteria sharing rules run after commit, which a test never reaches. This grants what the rule
    // grants; scripts/check-integration-access.mjs proves the rule itself on committed records.
    private static void share(Account account, String groupName, String level) {
        insert as system new AccountShare(
            AccountId = account.Id,
            UserOrGroupId = groupId(groupName),
            AccountAccessLevel = level,
            OpportunityAccessLevel = 'None',
            CaseAccessLevel = 'None'
        );
    }

    private static Id groupId(String developerName) {
        return [
            SELECT Id
            FROM Group
            WHERE DeveloperName = :developerName AND Type = 'Regular'
            WITH SYSTEM_MODE
        ]
        .Id;
    }

    private static void assign(Id userId, String permissionSet) {
        Id permissionSetId = [SELECT Id FROM PermissionSet WHERE Name = :permissionSet].Id;
        Integer existing = [
            SELECT COUNT()
            FROM PermissionSetAssignment
            WHERE AssigneeId = :userId AND PermissionSetId = :permissionSetId
        ];
        if (existing == 0) {
            insert new PermissionSetAssignment(
                AssigneeId = userId,
                PermissionSetId = permissionSetId
            );
        }
    }

    private static Account customer(String customerId, Id ownerId) {
        Account account = new Account(
            Name = 'Synthetic Buyer ' + customerId,
            OwnerId = ownerId,
            AR_Customer_Id__c = customerId,
            Credit_Status__c = 'Watch'
        );
        insert as system account;
        return account;
    }

    private static AR_Event__c event(String key) {
        return new AR_Event__c(
            Event_Key__c = key,
            Type__c = 'INVOICE_ISSUED',
            Status__c = 'ACCEPTED'
        );
    }

    private static Invoice__c invoiceFor(Id accountId, String invoiceNumber) {
        return new Invoice__c(
            Invoice_Number__c = invoiceNumber,
            Account__c = accountId,
            Amount__c = 500,
            Open_Balance__c = 500,
            Status__c = 'Open'
        );
    }
}
