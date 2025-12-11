/*
Name        : accountButtonAction.js
Description : LWC for listing internal Salesforce files and archived Google Drive files,
              previewing files, and queuing files to archive (upload to Drive).
Date        :
Author      :
*/

import { LightningElement, api, wire } from 'lwc';
import getFiles from '@salesforce/apex/accFileController.getFiles';
import uploadFilesToDrive from '@salesforce/apex/accFileController.uploadFilesToDrive';
import getArchivedFilesFromDrive from '@salesforce/apex/accFileController.getArchivedFilesFromDrive';
import getDriveFileBase64 from '@salesforce/apex/accFileControllerProxy.getDriveFileBase64';
import { ShowToastEvent } from 'lightning/platformShowToastEvent';
import { refreshApex } from '@salesforce/apex';

export default class AccountButtonAction extends LightningElement {
    // Public API
    @api recordId;

    // State
    files = [];
    error;
    loading = false;
    mode = 'internal';

    // Preview state
    showPreviewModal = false;
    previewSrc = '';
    previewTitle = '';
    previewLoading = true;
    previewText = '';
    previewContentType = '';

    // Derived flags
    get isImage() { return this.previewContentType && this.previewContentType.startsWith('image/'); }
    get isText() { return this.previewContentType && (this.previewContentType.startsWith('text/') || this.previewContentType === 'application/json'); }
    get isOther() { return this.previewSrc && !this.isImage && !this.isText; }
    get hasFiles() { return this.files && this.files.length > 0; }

    // Helpers / UI flags
    currentBlobUrl = null;
    hideCheckboxInternal = false;
    hideCheckboxArchive = true;

    // Datatable columns
    columns = [
        { label: 'Title', fieldName: 'title', type: 'text' },
        { label: 'File Type', fieldName: 'fileType', type: 'text' },
        { label: 'Created Date', fieldName: 'createdDate', type: 'date'}
    ];

    columnsArchive = [
        { label: 'Title', fieldName: 'title', type: 'text' },
        { label: 'File Type', fieldName: 'fileType', type: 'text' },
        {
            label: 'Preview',
            type: 'button-icon',
            typeAttributes: {
                iconName: 'utility:preview',
                title: 'Preview',
                alternativeText: 'Preview',
                name: 'preview'
            },
            initialWidth: 70
        }
    ];

    // Selection state
    selectedRowIds = [];
    selectedRowsDetail = [];
    wiredResult;
    pendingPdfWindow = null;

    // UI getters
    get internalBtnVariant() { return this.mode === 'internal' ? 'brand' : 'neutral'; }
    get archiveBtnVariant() { return this.mode === 'archive' ? 'brand' : 'neutral'; }
    get showFiles() { return this.mode === 'internal'; }
    get showArchive() { return this.mode === 'archive'; }

    // Wire: internal Salesforce files
    @wire(getFiles, { recordId: '$recordId' })
    wiredFiles(result) {
        this.wiredResult = result;
        const { data, error } = result;
        if (data) {
            this.files = data;
            this.error = undefined;
        } else if (error) {
            this.error = error;
            this.files = [];
        }
    }

    // Init
    connectedCallback() {
        this.mode = 'internal';
        if (this.wiredResult && this.wiredResult.data) {
            this.files = this.wiredResult.data;
        }
    }

    // Switch to internal view
    handleView() {
        this.mode = 'internal';
        if (this.wiredResult && this.wiredResult.data) {
            this.files = this.wiredResult.data;
            this.selectedRowIds = [];
            this.selectedRowsDetail = [];
        }
    }

    // Fetch archived files from Apex (Drive)
    async handleArchive() {
        this.mode = 'archive';
        this.loading = true;
        this.error = undefined;
        try {
            const result = await getArchivedFilesFromDrive({ recordId: this.recordId });
            this.files = result || [];

            if (!this.files || this.files.length === 0) {
                this.showToast('Info', 'No archived files returned for this record.', 'info');
            } else {
                this.showToast('Success', this.files.length + ' archived files loaded.', 'success');
            }

            this.selectedRowIds = [];
            this.selectedRowsDetail = [];
        } catch (err) {
            this.error = err?.message || JSON.stringify(err);
            this.showToast('Error', 'Something went wrong while getting archived files. Check Apex logs.', 'error');
            this.files = [];
        } finally {
            this.loading = false;
        }
    }

    // Row selection handler
    handleRowSelection(event) {
        const selectedRows = event?.detail?.selectedRows || [];
        this.selectedRowIds = selectedRows.map(r => r.docId);
        this.selectedRowsDetail = selectedRows;
    }

    get hasSelection() {
        return Boolean(this.selectedRowIds && this.selectedRowIds.length > 0);
    }

    // Archive selected (upload to Drive via Apex batch)
    async handleArchiveSelected() {
        if (!this.hasSelection) return;
        this.loading = true;
        const selectedContentDocumentIds = this.selectedRowIds;
        this.files = this.files.filter(f => !selectedContentDocumentIds.includes(f.docId));
        this.selectedRowIds = [];
        this.selectedRowsDetail = [];
        try {
            const resp = await uploadFilesToDrive({ contentDocumentIds: selectedContentDocumentIds });
            this.showToast('Submitted', 'Upload job queued (batch).', 'success');
            if (this.wiredResult) await refreshApex(this.wiredResult);
            this.mode = 'internal';
        } catch (err) {
            this.showToast('Error', err?.message || JSON.stringify(err), 'error');
            this.error = err?.message || JSON.stringify(err);
        } finally {
            this.loading = false;
        }
    }

    // Row action (preview)
    handleRowAction(event) {
        const actionName = event.detail.action.name;
        const row = event.detail.row;
        if (actionName === 'preview') {
            this.openPreviewForRow(row);
        }
    }

    // Open preview for a single file row
    async openPreviewForRow(fileObj) {
        if (this.currentBlobUrl) {
            try { URL.revokeObjectURL(this.currentBlobUrl); } catch (e) {}
            this.currentBlobUrl = null;
        }

        this.pendingPdfWindow = null;
        this.previewSrc = '';
        this.previewTitle = fileObj?.title || '';
        this.previewLoading = true;
        this.previewText = '';
        this.previewContentType = '';
        this.showPreviewModal = true;

        const fileTypeLower = (fileObj?.fileType || '').toLowerCase();
        const viewUrlLower = (fileObj?.viewUrl || '').toLowerCase();
        const likelyPdf = fileTypeLower.includes('pdf') || viewUrlLower.includes('.pdf');

        if (this.mode === 'archive' && likelyPdf) {
            try { this.pendingPdfWindow = window.open('about:blank', '_blank'); } catch (e) { this.pendingPdfWindow = null; }
        }

        const candidateUrl = fileObj?.viewUrl || fileObj?.webViewLink || '';
        const isDrive = candidateUrl.includes('drive.google') || candidateUrl.includes('googleusercontent') || candidateUrl.includes('docs.google');
        if (!isDrive) {
            this.showToast('Error', 'No preview available', 'error');
            this.previewLoading = false;
            this.showPreviewModal = false;
            return;
        }

        // PDFs: fetch and open in new tab/window
        if (likelyPdf) {
            try {
                const proxyResult = await getDriveFileBase64({ fileId: fileObj.docId, exportPdf: true });
                const base64 = proxyResult.base64Body;
                const byteChars = atob(base64);
                const bytes = new Uint8Array(byteChars.length);
                for (let i = 0; i < byteChars.length; i++) bytes[i] = byteChars.charCodeAt(i);
                const blob = new Blob([bytes], { type: 'application/pdf' });
                const blobUrl = URL.createObjectURL(blob);
                this.currentBlobUrl = blobUrl;
                if (this.pendingPdfWindow && !this.pendingPdfWindow.closed) {
                    try { this.pendingPdfWindow.location.href = blobUrl; }
                    catch (e) { window.open(blobUrl, '_blank'); }
                } else {
                    window.open(blobUrl, '_blank');
                }
                this.previewLoading = false;
                this.showPreviewModal = false;
                return;
            } catch (e) {
                const url = fileObj.webViewLink || fileObj.webContentLink || candidateUrl;
                window.open(url, '_blank');
                this.previewLoading = false;
                this.showPreviewModal = false;
                return;
            }
        }

        // Non-PDF: proxy and display inline (image/text) or blob fallback
        try {
            const proxyResult = await getDriveFileBase64({ fileId: fileObj.docId, exportPdf: false });
            const base64 = proxyResult.base64Body;
            const contentType = proxyResult.contentType || 'application/octet-stream';
            this.previewContentType = contentType;

            if (contentType.startsWith('image/')) {
                this.previewSrc = 'data:' + contentType + ';base64,' + base64;
                this.previewLoading = false;
                return;
            }

            if (contentType.startsWith('text/') || contentType === 'application/json') {
                this.previewText = atob(base64);
                this.previewSrc = 'data:' + contentType + ';base64,' + base64;
                this.previewLoading = false;
                return;
            }

            const byteChars = atob(base64);
            const bytes = new Uint8Array(byteChars.length);
            for (let i = 0; i < byteChars.length; i++) bytes[i] = byteChars.charCodeAt(i);
            const blob = new Blob([bytes], { type: contentType });
            const blobUrl = URL.createObjectURL(blob);
            this.currentBlobUrl = blobUrl;
            this.previewSrc = blobUrl;
            this.previewLoading = false;
        } catch (e) {
            const url = fileObj.webViewLink || fileObj.webContentLink || candidateUrl;
            window.open(url, '_blank');
            this.previewLoading = false;
            this.showPreviewModal = false;
        }
    }

    // Image onload handler
    imageLoaded() { this.previewLoading = false; }

    // Close preview and cleanup
    closePreview() {
        if (this.currentBlobUrl) {
            try { URL.revokeObjectURL(this.currentBlobUrl); } catch (e) {}
            this.currentBlobUrl = null;
        }
        this.showPreviewModal = false;
        this.previewSrc = '';
        this.previewTitle = '';
        this.previewLoading = true;
        this.previewText = '';
        this.previewContentType = '';
    }

    // Toast helper
    showToast(title, message, variant = 'info') {
        this.dispatchEvent(new ShowToastEvent({ title, message, variant }));
    }
}
