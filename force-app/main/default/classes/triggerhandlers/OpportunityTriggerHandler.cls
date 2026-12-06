/**
 * Opportunity entry point work: when a deal moves to Closed Won, stores one INVOICE_REQUEST message
 * for the AR system in the same transaction (ADR 0023). If the save fails, the message goes with it;
 * if the save works, the message exists. Nothing is sent from here.
 *
 * Why Apex and not a Flow (ADR 0001, ADR 0023): a Flow cannot upsert on an external ID, and building
 * the JSON with a line summary in a Flow is hard to read and to test.
 *
 * `without sharing`: the rep who closes the deal does not see the outbox and may not see every
 * account field. The message must still be created and must carry the same facts for every user.
 * The class writes nothing else.
 */
public without sharing class OpportunityTriggerHandler {
    public static final String CLOSED_WON = 'Closed Won';
    public static final String INVOICE_REQUEST = 'INVOICE_REQUEST';

    /** The key of the message of one opportunity. */
    public static String keyFor(Id opportunityId) {
        return String.valueOf(opportunityId) + INVOICE_REQUEST;
    }

    /**
     * @param records the saved opportunities
     * @param oldById the values before the save, null on insert
     */
    public static void handle(List<Opportunity> records, Map<Id, Opportunity> oldById) {
        Set<Id> closedNow = new Set<Id>();
        for (Opportunity current : records) {
            Boolean wasWon = oldById != null && oldById.get(current.Id).StageName == CLOSED_WON;
            if (current.StageName == CLOSED_WON && !wasWon) {
                closedNow.add(current.Id);
            }
        }
        if (closedNow.isEmpty()) {
            return;
        }
        Set<String> keys = new Set<String>();
        for (Id opportunityId : closedNow) {
            keys.add(keyFor(opportunityId));
        }
        // A deal that is re-opened and closed again must not send a second invoice request, and
        // must not set a SENT message back to PENDING. Existing keys are skipped.
        Set<String> existing = OutboxSelector.existingKeys(keys);
        List<Outbound_Message__c> messages = new List<Outbound_Message__c>();
        for (Opportunity deal : OutboxSelector.forInvoiceRequest(closedNow)) {
            String key = keyFor(deal.Id);
            if (!existing.contains(key)) {
                messages.add(build(key, deal));
            }
        }
        if (messages.isEmpty()) {
            return;
        }
        // Upsert on the unique key: if another transaction made the row in between, the row is not
        // doubled. A failure here must stop the save of the deal, so allOrNone is true.
        Database.upsert(
            messages,
            Outbound_Message__c.Message_Key__c,
            true,
            AccessLevel.SYSTEM_MODE
        );
    }

    private static Outbound_Message__c build(String key, Opportunity deal) {
        List<Map<String, Object>> lines = new List<Map<String, Object>>();
        for (OpportunityLineItem line : deal.OpportunityLineItems) {
            lines.add(
                new Map<String, Object>{
                    'product' => line.Product2.Name,
                    'quantity' => line.Quantity,
                    'total' => line.TotalPrice
                }
            );
        }
        Map<String, Object> payload = new Map<String, Object>{
            'customerId' => deal.Account.AR_Customer_Id__c,
            'opportunityId' => deal.Id,
            'amount' => deal.Amount,
            'closeDate' => deal.CloseDate,
            'lines' => lines
        };
        return new Outbound_Message__c(
            Message_Key__c = key,
            Type__c = INVOICE_REQUEST,
            Status__c = 'PENDING',
            Attempts__c = 0,
            Next_Attempt_At__c = Datetime.now(),
            Payload__c = JSON.serialize(payload)
        );
    }
}
