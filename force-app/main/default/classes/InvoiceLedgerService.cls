public with sharing class InvoiceLedgerService {
    @TestVisible
    private static Store store = new PlatformStore();

    public class TransientException extends Exception {
    }

    @TestVisible
    private interface Store {
        List<Invoice__c> lockInvoices(Set<String> invoiceNumbers);
        List<Database.UpsertResult> save(List<Invoice__c> invoices);
    }

    @TestVisible
    private with sharing class PlatformStore implements Store {
        public List<Invoice__c> lockInvoices(Set<String> invoiceNumbers) {
            return new List<Invoice__c>();
        }

        public List<Database.UpsertResult> save(List<Invoice__c> invoices) {
            return new List<Database.UpsertResult>();
        }
    }

    public static void apply(List<String> eventKeys) {
    }

    public static void fail(List<String> eventKeys, String reason) {
    }
}
