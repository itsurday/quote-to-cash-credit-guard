/**
 * Invoice queries. `inherited sharing`: the caller's sharing applies, and `WITH USER_MODE` enforces
 * object and field access.
 */
public inherited sharing class InvoiceSelector {
    /** The ledger rows for the given invoice numbers, locked until the transaction ends. */
    public static List<Invoice__c> lockByNumbers(Set<String> invoiceNumbers) {
        return [
            SELECT
                Invoice_Number__c,
                Account__c,
                Amount__c,
                Open_Balance__c,
                Due_Date__c,
                Status__c,
                Last_Sequence__c
            FROM Invoice__c
            WHERE Invoice_Number__c IN :invoiceNumbers
            WITH USER_MODE
            FOR UPDATE
        ];
    }

    /** The open balance of the past-due invoices of each account. Accounts with none are absent. */
    public static Map<Id, Decimal> pastDueTotals(Set<Id> accountIds) {
        Map<Id, Decimal> totals = new Map<Id, Decimal>();
        for (AggregateResult row : [
            SELECT Account__c account, SUM(Open_Balance__c) total
            FROM Invoice__c
            WHERE Account__c IN :accountIds AND Status__c = 'Past_Due'
            WITH USER_MODE
            GROUP BY Account__c
        ]) {
            totals.put((Id) row.get('account'), (Decimal) row.get('total'));
        }
        return totals;
    }

    /** Up to `maxRows` unpaid invoices of one account, the earliest due date first. */
    public static List<Invoice__c> openByAccount(Id accountId, Integer maxRows) {
        return [
            SELECT Invoice_Number__c, Due_Date__c, Open_Balance__c, Status__c
            FROM Invoice__c
            WHERE Account__c = :accountId AND Status__c != 'Paid'
            WITH USER_MODE
            ORDER BY Due_Date__c ASC, Invoice_Number__c ASC
            LIMIT :maxRows
        ];
    }
}
