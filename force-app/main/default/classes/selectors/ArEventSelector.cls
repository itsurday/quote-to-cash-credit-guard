/**
 * AR event queries. `inherited sharing`: the caller's sharing applies, and `WITH USER_MODE` enforces
 * object and field access.
 */
public inherited sharing class ArEventSelector {
    /**
     * The stored events among the given keys that still wait to be applied, locked until the
     * transaction ends so that no second delivery can apply them at the same time.
     */
    public static List<AR_Event__c> lockAcceptedByKeys(Set<String> eventKeys) {
        return [
            SELECT Event_Key__c, Payload__c
            FROM AR_Event__c
            WHERE Event_Key__c IN :eventKeys AND Status__c = 'ACCEPTED'
            WITH USER_MODE
            FOR UPDATE
        ];
    }

    /** The newest `maxRows` events of one AR customer. */
    public static List<AR_Event__c> latestByCustomer(String customerId, Integer maxRows) {
        return [
            SELECT Type__c, Status__c, Reason__c, CreatedDate
            FROM AR_Event__c
            WHERE Customer_Id__c = :customerId
            WITH USER_MODE
            ORDER BY CreatedDate DESC, Event_Key__c DESC
            LIMIT :maxRows
        ];
    }
}
