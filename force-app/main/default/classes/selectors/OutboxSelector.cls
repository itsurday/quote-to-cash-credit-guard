/**
 * Outbox and opportunity queries. `inherited sharing`: the caller's sharing applies. The outbox reads
 * use `WITH USER_MODE`, so only users with `AR_Integration` (or an admin) can read messages. The two
 * methods that serve the Closed Won trigger use `WITH SYSTEM_MODE`, each with its reason.
 */
public inherited sharing class OutboxSelector {
    /** Messages the AR system should pick up now: PENDING or FAILED, due, the oldest due time first. */
    public static List<Outbound_Message__c> due(Datetime now, Integer maxRows) {
        return [
            SELECT Message_Key__c, Type__c, Payload__c, Attempts__c
            FROM Outbound_Message__c
            WHERE Status__c IN ('PENDING', 'FAILED') AND Next_Attempt_At__c <= :now
            WITH USER_MODE
            ORDER BY Next_Attempt_At__c ASC, Message_Key__c ASC
            LIMIT :maxRows
        ];
    }

    /** The messages with the given keys, locked so that two acknowledgements cannot interleave. */
    public static List<Outbound_Message__c> lockByKeys(Set<String> messageKeys) {
        return [
            SELECT Message_Key__c, Status__c, Attempts__c, Next_Attempt_At__c, Last_Error__c
            FROM Outbound_Message__c
            WHERE Message_Key__c IN :messageKeys
            WITH USER_MODE
            FOR UPDATE
        ];
    }

    /**
     * Which of the keys already have a message. System mode: the user who closes the deal usually
     * cannot read the outbox, but the answer decides whether a second message is made.
     */
    public static Set<String> existingKeys(Set<String> messageKeys) {
        Set<String> found = new Set<String>();
        for (Outbound_Message__c message : [
            SELECT Message_Key__c
            FROM Outbound_Message__c
            WHERE Message_Key__c IN :messageKeys
            WITH SYSTEM_MODE
        ]) {
            found.add(message.Message_Key__c);
        }
        return found;
    }

    /**
     * The opportunities with what the invoice request needs. System mode: the message must carry the
     * same facts whoever closes the deal, not what that user may see.
     */
    public static List<Opportunity> forInvoiceRequest(Set<Id> opportunityIds) {
        return [
            SELECT
                Amount,
                CloseDate,
                Account.AR_Customer_Id__c,
                (SELECT Product2.Name, Quantity, TotalPrice FROM OpportunityLineItems ORDER BY Id)
            FROM Opportunity
            WHERE Id IN :opportunityIds
            WITH SYSTEM_MODE
        ];
    }
}
