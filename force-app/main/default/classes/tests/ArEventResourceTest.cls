/** The HTTP contract of POST /services/apexrest/ar/v1/events. */
@IsTest
private class ArEventResourceTest {
    private static final String PATH = '/ar/v1/events';

    @IsTest
    static void answersEveryEventInOrder() {
        ArTestData.sharedCustomer('C-300');

        RestResponse response = post(
            PATH,
            batch(
                new List<Object>{
                    ArTestData.event('evt-1', 'C-300'),
                    ArTestData.event('evt-2', 'C-NONE')
                }
            )
        );

        Assert.areEqual(200, response.statusCode);
        Assert.areEqual('application/json', response.headers.get('Content-Type'));
        List<Object> results = (List<Object>) parse(response).get('results');
        Assert.areEqual(2, results.size());
        Assert.areEqual(
            new Map<String, Object>{ 'index' => 0, 'eventId' => 'evt-1', 'status' => 'ACCEPTED' },
            (Map<String, Object>) results[0]
        );
        Map<String, Object> rejected = (Map<String, Object>) results[1];
        Assert.areEqual('REJECTED', rejected.get('status'));
        Assert.areEqual('UNKNOWN_CUSTOMER', rejected.get('reason'));
    }

    @IsTest
    static void refusesABodyThatIsNotABatch() {
        List<String> bodies = new List<String>{
            null,
            '',
            'not json',
            'null',
            '[]',
            '{}',
            '{"events": {}}',
            '{"events": []}',
            '{"events": [{}], "extra": 1}'
        };
        for (String body : bodies) {
            assertError(post(PATH, body), 400, 'INVALID_REQUEST');
        }
        Assert.areEqual(0, ArTestData.storedEvents().size());
    }

    @IsTest
    static void refusesMoreThanTwoHundredEvents() {
        List<Object> events = new List<Object>();
        for (Integer i = 0; i < 201; i++) {
            events.add(ArTestData.event('evt-' + i, 'C-301'));
        }

        assertError(post(PATH, batch(events)), 400, 'INVALID_REQUEST');
        Assert.areEqual(0, ArTestData.storedEvents().size());
    }

    @IsTest
    static void anyOtherPathIsNotFound() {
        assertError(post('/ar/v1/invoices', '{"events": [{}]}'), 404, 'NOT_FOUND');
    }

    @IsTest
    static void aStorageFailureAsksTheSenderToRetry() {
        ArTestData.sharedCustomer('C-302');
        ArEventIntakeService.gateway = new BrokenStore();

        RestResponse response = post(
            PATH,
            batch(new List<Object>{ ArTestData.event('evt-1', 'C-302') })
        );

        assertError(response, 503, 'TEMPORARY_FAILURE');
        Assert.isFalse(
            response.responseBody.toString().contains('REQUIRED_FIELD_MISSING'),
            'Internal errors stay inside the org'
        );
    }

    private static String batch(List<Object> events) {
        return JSON.serialize(new Map<String, Object>{ 'events' => events });
    }

    private static RestResponse post(String path, String body) {
        RestRequest request = new RestRequest();
        request.httpMethod = 'POST';
        request.requestURI = path;
        request.requestBody = body == null ? null : Blob.valueOf(body);
        RestContext.request = request;
        RestContext.response = new RestResponse();
        ArEventResource.receive();
        return RestContext.response;
    }

    private static Map<String, Object> parse(RestResponse response) {
        return (Map<String, Object>) JSON.deserializeUntyped(response.responseBody.toString());
    }

    private static void assertError(RestResponse response, Integer status, String code) {
        Assert.areEqual(status, response.statusCode);
        Map<String, Object> error = (Map<String, Object>) parse(response).get('error');
        Assert.areEqual(code, error.get('code'));
        Assert.isTrue(String.isNotBlank((String) error.get('message')));
    }

    private class BrokenStore implements ArEventIntakeService.Gateway {
        public List<Database.SaveResult> store(List<AR_Event__c> rows) {
            return Database.insert(
                new List<AR_Event__c>{ new AR_Event__c() },
                false,
                AccessLevel.SYSTEM_MODE
            );
        }

        public List<Database.SaveResult> publish(List<AR_Signal__e> signals) {
            return new List<Database.SaveResult>();
        }
    }
}
