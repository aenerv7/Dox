import type {CommandResult} from "../shared/types";
import {toUrlFilename} from "../shared/url";
import {basenameOf, toResponseMeta} from "./response-meta";

const HTTP_OK = 200;
const DOWNLOAD_MIME_TYPES = new Set(["application/octet-stream", "application/zip", "application/x-7z-compressed", "application/vnd.rar", "application/gzip"]);

type ResponseDetails = chrome.webRequest.OnHeadersReceivedDetails & {originUrl?: string; documentUrl?: string};
type Decision = chrome.webRequest.BlockingResponse | undefined;
type DownloadSpec = {url: string; filename: string; size: number; canUseRange: boolean; pageUrl: string};
// Unlike Chromium, Firefox waits for promises returned by blocking listeners.
declare const browser: {webRequest: {onHeadersReceived: {addListener(
  listener: (details: ResponseDetails) => Promise<Decision> | Decision,
  filter: chrome.webRequest.RequestFilter, options: ("blocking" | "responseHeaders")[],
): void}}};

export function registerFirefoxDownloads(
  canTake: (url: string, filename: string, size: number, pageUrl: string) => Promise<boolean>,
  send: (spec: DownloadSpec) => Promise<CommandResult | null>,
) {
  // Firefox creates DownloadItems only after it asks where to save, so the handoff has to
  // happen at the response boundary. Hold identifiable downloads, and keep the original
  // response whenever the desktop does not accept the task.
  browser.webRequest.onHeadersReceived.addListener((details) => {
    if (details.method !== "GET" || details.statusCode !== HTTP_OK || details.tabId < 0) {
      return;
    }
    const meta = toResponseMeta(details.responseHeaders);
    if (!meta.isAttachment && !DOWNLOAD_MIME_TYPES.has(meta.mime)) {
      return;
    }

    return (async () => {
      try {
        const filename = meta.filename || basenameOf(toUrlFilename(details.url)) || "resource";
        const pageUrl = details.documentUrl || details.originUrl || "";
        if (!await canTake(details.url, filename, meta.hasSize ? meta.size : -1, pageUrl)) {
          return;
        }
        const result = await send({url: details.url, filename, size: meta.size, canUseRange: meta.canUseRange, pageUrl});
        if (result?.ok) {
          return {cancel: true};
        }
      } catch {
        // Desktop or queue unavailable: let Firefox continue with the same request.
      }
    })();
  }, {urls: ["http://*/*", "https://*/*"], types: ["main_frame", "sub_frame"]}, ["blocking", "responseHeaders"]);
}
