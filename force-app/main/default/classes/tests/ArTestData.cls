/**
 * Fixtures shared by the intake tests: the integration persona, AR customers and event payloads.
 * Fixtures say `as system`: at this API version Apex runs in user mode unless told otherwise.
 */
@IsTest
public class ArTestData {
    private static final String INTEGRATION_GROUP = 'AR_Integration_Access';

    /** A user that holds only the AR_Integration permission set and its group. */
    public static User integrationUser() {
        User person = userWithoutAccess();
        // Users, assignments and memberships are setup objects: keep them in their own context.
        System.runAs(new User(Id = UserInfo.getUserId())) {
            PermissionSet granted = [SELECT Id FROM PermissionSet WHERE Name = 'AR_Integration'];
            insert new PermissionSetAssignment(
                AssigneeId = person.Id,
                PermissionSetId = granted.Id
            );
            insert new GroupMember(GroupId = integrationGroupId(), UserOrGroupId = person.Id);
        }
        return person;
    }

    public static User userWithoutAccess() {
        User person = new User(
            Alias = 'persona',
            Email = 'persona@example.com',
            LastName = 'Persona',
            Username = 'intake.' + Crypto.getRandomLong() + '@qtc-guard.example.com',
            ProfileId = [SELECT Id FROM Profile WHERE Name = 'Standard Platform User']
            .Id,
            TimeZoneSidKey = 'America/Chicago',
            LocaleSidKey = 'en_US',
            LanguageLocaleKey = 'en_US',
            EmailEncodingKey = 'UTF-8'
        );
        System.runAs(new User(Id = UserInfo.getUserId())) {
            insert person;
        }
        return person;
    }

    /**
     * An AR customer that the integration group can see. Criteria sharing rules run after commit,
     * which a test never reaches, so the share is made by hand.
     */
    public static Account sharedCustomer(String customerId) {
        Account account = unsharedCustomer(customerId);
        insert as system new AccountShare(
            AccountId = account.Id,
            UserOrGroupId = integrationGroupId(),
            AccountAccessLevel = 'Edit',
            OpportunityAccessLevel = 'None',
            CaseAccessLevel = 'None'
        );
        return account;
    }

    public static Account unsharedCustomer(String customerId) {
        Account account = new Account(
            Name = 'Synthetic Buyer ' + customerId,
            AR_Customer_Id__c = customerId
        );
        insert as system account;
        return account;
    }

    /** A valid INVOICE_ISSUED event, as the JSON parser would hand it over. */
    public static Map<String, Object> event(String eventId, String customerId) {
        return new Map<String, Object>{
            'eventId' => eventId,
            'type' => 'INVOICE_ISSUED',
            'customerId' => customerId,
            'invoiceNumber' => 'INV-1',
            'sequence' => 1,
            'openBalance' => 1200.50,
            'amount' => 1200.50,
            'dueDate' => '2026-12-31'
        };
    }

    public static List<AR_Event__c> storedEvents() {
        return [
            SELECT
                Event_Key__c,
                Type__c,
                Customer_Id__c,
                Invoice_Number__c,
                Sequence__c,
                Status__c,
                Reason__c,
                Payload__c
            FROM AR_Event__c
            WITH SYSTEM_MODE
            ORDER BY Event_Key__c
        ];
    }

    private static Id integrationGroupId() {
        return [
            SELECT Id
            FROM Group
            WHERE DeveloperName = :INTEGRATION_GROUP AND Type = 'Regular'
            WITH SYSTEM_MODE
        ]
        .Id;
    }
}
