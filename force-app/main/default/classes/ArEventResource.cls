@RestResource(urlMapping='/ar/v1/*')
global with sharing class ArEventResource {
    @HttpPost
    global static void receive() {
        RestContext.response.statusCode = 501;
    }
}
