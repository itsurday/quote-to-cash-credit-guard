public inherited sharing class ArEventValidator {
    public class Check {
        public String eventId;
        public String eventType;
        public String customerId;
        public String invoiceNumber;
        public Long sequence;
        public String problem;
    }

    public static Check check(Object item) {
        return new Check();
    }
}
