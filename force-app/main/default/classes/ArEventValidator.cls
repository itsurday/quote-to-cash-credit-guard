/**
 * The rules one event must meet, as published in docs/api/ar-events.schema.json
 * (tests/scripts/ar-contract.test.mjs fails when the two drift apart). `inherited sharing`: it reads
 * no records.
 */
public inherited sharing class ArEventValidator {
    private static final String EVENT_ID_PATTERN = '[A-Za-z0-9][A-Za-z0-9._:-]{0,99}';
    private static final String IDENTIFIER_PATTERN = '[A-Za-z0-9][A-Za-z0-9._:-]{0,39}';
    private static final String DATE_PATTERN = '2[0-9]{3}-[0-9]{2}-[0-9]{2}';
    private static final Decimal MAX_MONEY = 999999999999.99;
    private static final Decimal MAX_SEQUENCE = 9007199254740991L;
    private static final String ISSUED = 'INVOICE_ISSUED';
    private static final Set<String> EVENT_TYPES = new Set<String>{
        ISSUED,
        'PAYMENT_APPLIED',
        'INVOICE_PAST_DUE',
        'CREDIT_HOLD_SET',
        'CREDIT_HOLD_RELEASED'
    };
    private static final Set<String> PROPERTIES = new Set<String>{
        'eventId',
        'type',
        'customerId',
        'invoiceNumber',
        'sequence',
        'openBalance',
        'amount',
        'dueDate'
    };

    /** What could be read from an event, and the first rule it breaks. */
    public class Check {
        public String eventId;
        public String eventType;
        public String customerId;
        public String invoiceNumber;
        /** Set only when the sequence is valid. */
        public Long sequence;
        /** Null when the event is valid. Otherwise it starts with the name of the property. */
        public String problem;
    }

    /** Checks one item of the batch, as returned by `JSON.deserializeUntyped`. */
    public static Check check(Object item) {
        Check result = new Check();
        if (!(item instanceof Map<String, Object>)) {
            result.problem = 'event must be a JSON object';
            return result;
        }
        Map<String, Object> event = (Map<String, Object>) item;
        result.eventId = text(event, 'eventId');
        result.eventType = text(event, 'type');
        result.customerId = text(event, 'customerId');
        result.invoiceNumber = text(event, 'invoiceNumber');
        if (sequenceProblem(event.get('sequence')) == null) {
            result.sequence = ((Decimal) event.get('sequence')).longValue();
        }
        result.problem = firstProblem(event, result);
        return result;
    }

    private static String firstProblem(Map<String, Object> event, Check read) {
        Boolean issued = read.eventType == ISSUED;
        List<String> problems = new List<String>{
            unknownProperty(event),
            patternProblem('eventId', read.eventId, EVENT_ID_PATTERN),
            EVENT_TYPES.contains(read.eventType) ? null : 'type must be a known event type',
            patternProblem('customerId', read.customerId, IDENTIFIER_PATTERN),
            patternProblem('invoiceNumber', read.invoiceNumber, IDENTIFIER_PATTERN),
            sequenceProblem(event.get('sequence')),
            moneyProblem(event, 'openBalance', true),
            moneyProblem(event, 'amount', issued),
            dateProblem(event, 'dueDate', issued)
        };
        for (String problem : problems) {
            if (problem != null) {
                return problem;
            }
        }
        return null;
    }

    private static String text(Map<String, Object> event, String name) {
        Object value = event.get(name);
        return value instanceof String ? (String) value : null;
    }

    // A misspelt optional property would otherwise be dropped without a word.
    private static String unknownProperty(Map<String, Object> event) {
        for (String name : event.keySet()) {
            if (!PROPERTIES.contains(name)) {
                return name + ' is not a property of the contract';
            }
        }
        return null;
    }

    private static String patternProblem(String name, String value, String rule) {
        if (value != null && Pattern.matches(rule, value)) {
            return null;
        }
        return name + ' must be a string that matches ' + rule;
    }

    private static String sequenceProblem(Object value) {
        if (value instanceof Decimal) {
            Decimal found = (Decimal) value;
            if (found >= 1 && found <= MAX_SEQUENCE && found == found.setScale(0)) {
                return null;
            }
        }
        return 'sequence must be a whole number from 1 to ' + MAX_SEQUENCE;
    }

    private static String moneyProblem(Map<String, Object> event, String name, Boolean required) {
        if (!required && !event.containsKey(name)) {
            return null;
        }
        Object value = event.get(name);
        if (value instanceof Decimal) {
            Decimal found = (Decimal) value;
            if (found >= 0 && found <= MAX_MONEY && found == found.setScale(2)) {
                return null;
            }
        }
        return name + ' must be a number from 0 to ' + MAX_MONEY + ' with at most 2 decimals';
    }

    private static String dateProblem(Map<String, Object> event, String name, Boolean required) {
        if (!required && !event.containsKey(name)) {
            return null;
        }
        String value = text(event, name);
        if (value != null && Pattern.matches(DATE_PATTERN, value)) {
            List<String> parts = value.split('-');
            Integer year = Integer.valueOf(parts[0]);
            Integer month = Integer.valueOf(parts[1]);
            Integer day = Integer.valueOf(parts[2]);
            if (month >= 1 && month <= 12 && day >= 1 && day <= Date.daysInMonth(year, month)) {
                return null;
            }
        }
        return name + ' must be a calendar date, YYYY-MM-DD';
    }
}
