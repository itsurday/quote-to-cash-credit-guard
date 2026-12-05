/**
 * Fixtures shared by the intake and ledger tests: personas, AR customers and event payloads.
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
        shareWithIntegration(account);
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

    /** A later change to invoice INV-1. Only INVOICE_ISSUED carries an amount and a due date. */
    public static Map<String, Object> change(
        String eventId,
        String customerId,
        String type,
        Integer sequence,
        Decimal openBalance
    ) {
        Map<String, Object> payload = event(eventId, customerId);
        payload.put('type', type);
        payload.put('sequence', sequence);
        payload.put('openBalance', openBalance);
        if (type != 'INVOICE_ISSUED') {
            payload.remove('amount');
            payload.remove('dueDate');
        }
        return payload;
    }

    /** Stores the events through the real intake, as the given user. */
    public static void post(User sender, List<Object> items) {
        System.runAs(sender) {
            ArEventIntakeService.receive(items);
        }
    }

    public static AR_Event__c storedEvent(String eventKey) {
        return [
            SELECT Status__c, Reason__c
            FROM AR_Event__c
            WHERE Event_Key__c = :eventKey
            WITH SYSTEM_MODE
        ];
    }

    public static List<Invoice__c> invoices() {
        return [
            SELECT
                Invoice_Number__c,
                Account__c,
                Amount__c,
                Open_Balance__c,
                Due_Date__c,
                Status__c,
                Last_Sequence__c,
                LastModifiedById
            FROM Invoice__c
            WITH SYSTEM_MODE
            ORDER BY Invoice_Number__c
        ];
    }

    public static Account creditOf(Id accountId) {
        return [
            SELECT Credit_Status__c, Past_Due_Amount__c, Credit_Hold__c
            FROM Account
            WHERE Id = :accountId
            WITH SYSTEM_MODE
        ];
    }

    /** Thresholds the tests own, so a change by Finance cannot break them. */
    public static Credit_Policy__mdt policy() {
        return new Credit_Policy__mdt(
            Watch_Past_Due_Amount__c = 100,
            Hold_Past_Due_Amount__c = 1000
        );
    }

    /**
     * `Test.getEventBus().deliver()` runs the trigger as Automated Process, whatever the
     * PlatformEventSubscriberConfig says. That user's licence refuses `ApiEnabled`, so it cannot
     * take AR_Integration itself. It gets a copy of the set's object and field grants instead: the
     * delivered tests then run in user mode with the same data access as the real subscriber.
     */
    public static Id testSubscriber() {
        Id subscriber = [SELECT Id FROM User WHERE Alias = 'autoproc' WITH SYSTEM_MODE LIMIT 1].Id;
        System.runAs(new User(Id = UserInfo.getUserId())) {
            Id source = [SELECT Id FROM PermissionSet WHERE Name = 'AR_Integration'].Id;
            PermissionSet copy = new PermissionSet(
                Name = 'AR_Test_Subscriber',
                Label = 'AR Test Subscriber'
            );
            insert as system copy;
            List<SObject> grants = new List<SObject>();
            for (ObjectPermissions found : [
                SELECT SobjectType, PermissionsRead, PermissionsCreate, PermissionsEdit
                FROM ObjectPermissions
                WHERE ParentId = :source
            ]) {
                ObjectPermissions grant = found.clone(false);
                grant.ParentId = copy.Id;
                grants.add(grant);
            }
            for (FieldPermissions found : [
                SELECT SobjectType, Field, PermissionsRead, PermissionsEdit
                FROM FieldPermissions
                WHERE ParentId = :source
            ]) {
                FieldPermissions grant = found.clone(false);
                grant.ParentId = copy.Id;
                grants.add(grant);
            }
            for (SObject grant : grants) {
                insert as system grant;
            }
            insert as system new PermissionSetAssignment(
                AssigneeId = subscriber,
                PermissionSetId = copy.Id
            );
        }
        return subscriber;
    }

    /**
     * An AR customer for a delivered test. Automated Process cannot join a group or take a share,
     * so it owns the account; the intake persona still sees it through the group.
     */
    public static Account customerOwnedBy(Id owner, String customerId) {
        Account account = unsharedCustomer(customerId);
        account.OwnerId = owner;
        update as system account;
        // After the owner change, which removes manual shares.
        shareWithIntegration(account);
        return account;
    }

    /** Makes the stored events visible to the delivered trigger, for the same reason. */
    public static void handEventsTo(Id owner) {
        List<AR_Event__c> events = [SELECT Id FROM AR_Event__c WITH SYSTEM_MODE];
        for (AR_Event__c stored : events) {
            stored.OwnerId = owner;
        }
        update as system events;
    }

    private static void shareWithIntegration(Account account) {
        insert as system new AccountShare(
            AccountId = account.Id,
            UserOrGroupId = integrationGroupId(),
            AccountAccessLevel = 'Edit',
            OpportunityAccessLevel = 'None',
            CaseAccessLevel = 'None'
        );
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
