public with sharing class ArSignalTriggerHandler {
    @TestVisible
    private static Delivery delivery;

    @TestVisible
    private interface Delivery {
        Integer retries();
        void checkpoint(AR_Signal__e signal);
    }

    public static void handle(List<AR_Signal__e> signals) {
    }
}
