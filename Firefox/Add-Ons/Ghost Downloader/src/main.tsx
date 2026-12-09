import {FluentProvider} from "@fluentui/react-components";
import {StrictMode} from "react";
import {createRoot} from "react-dom/client";

import {App} from "./popup/App";
import {useThemePreference} from "./popup/useThemePreference";
import "./index.css";

// This build has no side panel, so the popup layout applies even when the panel is
// shown through the Firefox popup-window fallback.
document.documentElement.dataset.surface = "popup";

document.documentElement.lang = chrome.i18n.getUILanguage();
document.title = chrome.i18n.getMessage("extensionName");

function PopupRoot() {
  const { theme, themePreference, setThemePreference } = useThemePreference();

  return (
    <FluentProvider className="gd4b-provider" theme={theme}>
      <App
        themePreference={themePreference}
        onThemePreferenceChange={(nextPreference) => void setThemePreference(nextPreference)}
      />
    </FluentProvider>
  );
}

createRoot(document.getElementById("app") as HTMLElement).render(
  <StrictMode>
    <PopupRoot />
  </StrictMode>,
);
