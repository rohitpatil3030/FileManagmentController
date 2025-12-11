/*
Name          : accFileControllerProxy.cls
Description   : Proxy class to fetch files from Google Drive (returns base64 + contentType).
                Uses Named Credential 'GoogleDrive_NC'.
Date          Version   Author   Summary of change
-----         -----     -----    -----------------
*/
public with sharing class accFileControllerProxy {

    // Maximum file size (bytes) allowed to be proxied (configured via Custom Label)
    private static final Integer MAX_BYTES = Integer.valueOf(System.Label.MaxFileSize);

    // Result DTO returned to client
    public class ProxyResult {
        @AuraEnabled public String base64Body { get; set; }
        @AuraEnabled public String contentType { get; set; }
        @AuraEnabled public Integer contentLength { get; set; }
    }

    /*
    Author : 
    date   : 
    param  : fileId (Drive file id), exportPdf (not used in simple implementation but kept for callers)
    return : ProxyResult containing base64Body, contentType, contentLength
    Description : Fetches file binary from Google Drive via Named Credential 'GoogleDrive_NC' and
                  returns a base64 encoded body and content type for client-side preview/download.
    Summary of changeg : kept simple, removed debug output
    */
    @AuraEnabled
    public static ProxyResult getDriveFileBase64(String fileId, Boolean exportPdf) {
        if (String.isBlank(fileId)) {
            throw new AuraHandledException('Missing fileId');
        }

        ProxyResult out = new ProxyResult();

        try {
            String encodedId = EncodingUtil.urlEncode(fileId, 'UTF-8');
            String endpoint = 'callout:GoogleDrive_NC/drive/v3/files/' + encodedId + '?alt=media';

            HttpRequest req = new HttpRequest();
            req.setEndpoint(endpoint);
            req.setMethod('GET');
            req.setTimeout(60000);

            Http http = new Http();
            HttpResponse res = http.send(req);

            if (res == null) {
                throw new AuraHandledException('No response from Drive API');
            }

            Integer status = res.getStatusCode();
            if (status < 200 || status >= 300) {
                String body = res.getBody();
                throw new AuraHandledException('Drive API returned status ' + status + ' - ' + body);
            }

            Blob bodyBlob = res.getBodyAsBlob();
            Integer blobSize = (bodyBlob == null) ? 0 : bodyBlob.size();

            if (blobSize > MAX_BYTES) {
                throw new AuraHandledException('File too large to proxy (size: ' + blobSize + ' bytes)');
            }

            String b64 = (bodyBlob == null) ? '' : EncodingUtil.base64Encode(bodyBlob);
            String contentType = res.getHeader('Content-Type');
            if (String.isBlank(contentType)) {
                contentType = 'application/octet-stream';
            }

            out.base64Body = b64;
            out.contentType = contentType;
            out.contentLength = blobSize;

            return out;

        } catch (AuraHandledException ex) {
            throw ex;
        } catch (Exception ex) {
            throw new AuraHandledException('Failed to fetch file from Drive: ' + ex.getMessage());
        }
    }

    /*
    Author : 
    date   : 
    param  : ext - file extension
    return : mime type string
    Description : Maps common file extensions to MIME types.
    Summary of changeg : kept simple, removed debug output
    */
    private static String mapExtensionToMime(String ext) {
        if (String.isBlank(ext)) return 'application/octet-stream';
        switch on ext {
            when 'pdf'   { return 'application/pdf'; }
            when 'png'   { return 'image/png'; }
            when 'jpg'   { return 'image/jpeg'; }
            when 'jpeg'  { return 'image/jpeg'; }
            when 'gif'   { return 'image/gif'; }
            when 'bmp'   { return 'image/bmp'; }
            when 'webp'  { return 'image/webp'; }
            when 'txt'   { return 'text/plain'; }
            when 'csv'   { return 'text/csv'; }
            when 'json'  { return 'application/json'; }
            when 'xml'   { return 'application/xml'; }
            when 'html'  { return 'text/html'; }
            when 'htm'   { return 'text/html'; }
            when else    { return 'application/octet-stream'; }
        }
    }
}
