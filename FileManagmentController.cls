/*
Name          : accFileController.cls
Description   : Controller providing methods for LWC - list internal files, start Drive upload batch,
                and fetch archived files from Google Drive. Uses Named Credential 'GoogleDrive_NC'.
Date          Version   Author   Summary of change
-----         -----     -----    -----------------
*/
public with sharing class accFileController {

    /*
    Author : 
    date   : 
    param  : recordId - Salesforce record Id
    return : List<FileWrapper>
    Description : Returns list of ContentDocument linked to the given recordId (internal Salesforce files).
    Summary of changeg : kept simple, cacheable read for LWC
    */
    @AuraEnabled(cacheable=true)
    public static List<FileWrapper> getFiles(Id recordId) {
        List<FileWrapper> results = new List<FileWrapper>();
        if (recordId == null) return results;

        List<ContentDocumentLink> cdls = [
            SELECT ContentDocumentId,
                   ContentDocument.Title,
                   ContentDocument.FileType,
                   ContentDocument.CreatedDate,
                   ContentDocument.CreatedBy.Name,
                   ContentDocument.LatestPublishedVersionId
            FROM ContentDocumentLink
            WHERE LinkedEntityId = :recordId
              AND ContentDocument.IsArchived = false
            ORDER BY ContentDocument.CreatedDate DESC
        ];

        for (ContentDocumentLink cdl : cdls) {
            results.add(new FileWrapper(
                cdl.ContentDocumentId,
                cdl.ContentDocument.Title,
                cdl.ContentDocument.FileType,
                cdl.ContentDocument.CreatedDate,
                cdl.ContentDocument.CreatedBy != null ? cdl.ContentDocument.CreatedBy.Name : null,
                cdl.ContentDocument.LatestPublishedVersionId,
                null,
                null
            ));
        }
        return results;
    }

    /*
    Author : 
    date   : 
    param  : contentDocumentIds - list of ContentDocument Ids to upload to Drive
    return : Id (Apex batch job id) or null
    Description : Starts UploadFilesToDriveBatch to upload selected ContentDocuments to Google Drive.
    Summary of changeg : kept simple
    */
    @AuraEnabled
    public static Id uploadFilesToDrive(List<Id> contentDocumentIds) {
        if (contentDocumentIds == null || contentDocumentIds.isEmpty()) return null;
        UploadFilesToDriveBatch batch = new UploadFilesToDriveBatch(new List<Id>(contentDocumentIds));
        Id jobId = Database.executeBatch(batch, 1);
        return jobId;
    }

    /*
    Author : 
    date   : 
    param  : recordId - Salesforce record Id used to search Drive file names
    return : List<FileWrapper>
    Description : Fetches archived files from Google Drive folder (System.Label.GoogleDrive_FolderId).
                  Searches for files whose name contains the recordId. Uses Named Credential 'GoogleDrive_NC'.
    Summary of changeg : kept simple, removed debug output
    */
    @AuraEnabled
    public static List<FileWrapper> getArchivedFilesFromDrive(Id recordId) {
        List<FileWrapper> wrappers = new List<FileWrapper>();
        String folderId = System.Label.GoogleDrive_FolderId;
        if (String.isBlank(folderId) || recordId == null) {
            return wrappers;
        }

        // Look for the recordId in the Drive filename (simple naming convention)
        String nameContains = String.valueOf(recordId);
        String q = '\'' + folderId + '\' in parents and trashed = false and name contains \'' + String.escapeSingleQuotes(nameContains) + '\'';
        String encodedQuery = EncodingUtil.urlEncode(q, 'UTF-8');
        String endpoint = 'callout:GoogleDrive_NC/drive/v3/files?q=' + encodedQuery +
                          '&fields=files(id,name,mimeType,size,webViewLink,webContentLink,createdTime,modifiedTime)' +
                          '&pageSize=200';

        HttpRequest req = new HttpRequest();
        req.setEndpoint(endpoint);
        req.setMethod('GET');
        req.setTimeout(60000);

        Http http = new Http();
        try {
            HttpResponse res = http.send(req);

            if (res == null) {
                return wrappers;
            }

            if (res.getStatusCode() == 200 && res.getBody() != null) {
                Map<String, Object> parsed = (Map<String, Object>) JSON.deserializeUntyped(res.getBody());
                List<Object> files = (List<Object>) parsed.get('files');

                if (files != null) {
                    for (Object f : files) {
                        Map<String, Object> file = (Map<String, Object>) f;
                        String id = String.valueOf(file.get('id'));
                        String name = String.valueOf(file.get('name'));
                        String mime = String.valueOf(file.get('mimeType'));
                        String webViewLink = String.valueOf(file.get('webViewLink'));
                        String webContentLink = String.valueOf(file.get('webContentLink'));
                        String viewUrl = (webViewLink != null && webViewLink != 'null') ? webViewLink : webContentLink;
                        wrappers.add(new FileWrapper(id, name, mime, null, null, null, webViewLink, viewUrl));
                    }
                }
            }
        } catch (Exception ex) {
            // keep simple: swallow exception and return whatever we have
            // client will get an empty list in failure cases
            throw new AuraHandledException('Failed to fetch archived files from Drive: ' + ex.getMessage());
        }

        return wrappers;
    }

    /*
    Simple wrapper used to return upload results to client (kept for potential future use)
    */
    public class UploadResult {
        @AuraEnabled public Boolean success { get; set; }
        @AuraEnabled public String message { get; set; }
        @AuraEnabled public List<Id> successIds { get; set; }
        @AuraEnabled public List<String> driveFileIds { get; set; }
        @AuraEnabled public List<String> details { get; set; }
    }

    /*
    Lightweight DTO sent to the LWC.
    Fields are annotated with @AuraEnabled so they are serializable to the client.
    */
    public class FileWrapper {
        @AuraEnabled public String docId { get; set; }
        @AuraEnabled public String title { get; set; }
        @AuraEnabled public String fileType { get; set; }
        @AuraEnabled public Datetime createdDate { get; set; }
        @AuraEnabled public String createdBy { get; set; }
        @AuraEnabled public String versionId { get; set; }
        @AuraEnabled public String webViewLink { get; set; }
        @AuraEnabled public String viewUrl { get; set; }

        public FileWrapper(String docId, String title, String fileType,
                           Datetime createdDate, String createdBy, String versionId,
                           String webViewLink, String viewUrl) {
            this.docId = docId;
            this.title = title;
            this.fileType = fileType;
            this.createdDate = createdDate;
            this.createdBy = createdBy;
            this.versionId = versionId;
            this.webViewLink = webViewLink;
            this.viewUrl = viewUrl;
        }
    }
}
