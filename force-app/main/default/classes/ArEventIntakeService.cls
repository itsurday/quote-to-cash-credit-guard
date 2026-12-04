public with sharing class ArEventIntakeService {
    public class EventResult {
        public Integer index;
        public String eventId;
        public String status;
        public String reason;
        public String detail;
    }

    public class StorageException extends Exception {
    }

    @TestVisible
    private interface Gateway {
        List<Database.SaveResult> store(List<AR_Event__c> rows);
        List<Database.SaveResult> publish(List<AR_Signal__e> signals);
    }

    @TestVisible
    private class PlatformGateway implements Gateway {
        public List<Database.SaveResult> store(List<AR_Event__c> rows) {
            return new List<Database.SaveResult>();
        }

        public List<Database.SaveResult> publish(List<AR_Signal__e> signals) {
            return new List<Database.SaveResult>();
        }
    }

    @TestVisible
    private static Gateway gateway = new PlatformGateway();

    public static List<EventResult> receive(List<Object> items) {
        return new List<EventResult>();
    }
}
