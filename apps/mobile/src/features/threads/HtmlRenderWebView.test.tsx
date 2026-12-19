import { act, type ReactNode } from "react";
import { createRoot } from "react-dom/client";
import { htmlRenderTheme } from "@t3tools/shared/htmlRender";
import { T3_CODE_DARK_THEME_COLORS } from "@t3tools/shared/themePalettes";
import {
  createOnShouldStartLoadWithRequest,
  defaultOriginWhitelist,
} from "react-native-webview/src/WebViewShared";
import { expect, it, onTestFinished, vi } from "vite-plus/test";

type WebViewProps = {
  readonly originWhitelist?: ReadonlyArray<string>;
  readonly onShouldStartLoadWithRequest?: (request: {
    url: string;
    isTopFrame?: boolean;
  }) => boolean;
};

const webView = vi.hoisted(() => ({ props: null as WebViewProps | null }));

vi.mock("react-native", () => {
  const Slot = (props: { readonly children?: ReactNode }) => <div>{props.children}</div>;
  return {
    View: Slot,
    Text: Slot,
    Pressable: Slot,
    ActivityIndicator: Slot,
    Platform: { OS: "ios" },
    Linking: { canOpenURL: vi.fn(async () => false), openURL: vi.fn(async () => {}) },
    StyleSheet: { create: <T,>(styles: T) => styles },
  };
});
vi.mock("react-native-webview", () => ({
  WebView: (props: WebViewProps) => {
    webView.props = props;
    return null;
  },
}));
vi.mock("@react-navigation/native", () => ({ useNavigation: () => ({ navigate: vi.fn() }) }));
vi.mock("../../components/ui/AppActivityIndicator", () => ({ AppActivityIndicator: () => null }));
vi.mock("../../components/ui/AppSymbol", () => ({ SymbolView: () => null }));
vi.mock("../../components/ui/FilePreviewModal", () => ({ FilePreviewModal: () => null }));
vi.mock("../../components/ui/AppText", () => ({
  AppText: (props: { readonly children?: ReactNode }) => <span>{props.children}</span>,
}));
vi.mock("../../lib/htmlRenderTheme", () => ({
  mobileHtmlRenderTheme: () => htmlRenderTheme(T3_CODE_DARK_THEME_COLORS, "dark"),
}));
vi.mock("../../lib/webViewDecelerationRate", () => ({ webViewDecelerationRate: "normal" }));
vi.mock("../../native/useOpenPullRequest", () => ({ useOpenPullRequest: () => vi.fn() }));
vi.mock("../../state/assets", () => ({
  useAssetUrlState: () => ({ _tag: "Initial" }),
  useRefreshAssetUrl: () => vi.fn(),
}));
vi.mock("../settings/appearance/AppearancePreferencesProvider", () => ({
  useAppearancePreferences: () => ({
    themeId: "t3-code",
    themeAppearance: "dark",
    themeVariables: {},
    systemColorsActive: false,
  }),
}));

import { HtmlRenderWebView } from "./HtmlRenderWebView";

const pageUri = "http://192.168.1.20:3773/api/assets/abc/report.html?token=t";

// Runs the props the component hands to the WebView through react-native-webview's own
// load rule, as the iOS WebView does, and returns whether the load starts.
function startsLoad(request: { url: string; isTopFrame: boolean }): boolean {
  const props = webView.props!;
  const loadRequest = vi.fn();
  createOnShouldStartLoadWithRequest(
    loadRequest,
    props.originWhitelist ?? defaultOriginWhitelist,
    props.onShouldStartLoadWithRequest,
  )({ nativeEvent: { ...request, lockIdentifier: 1 } } as never);
  return loadRequest.mock.calls[0]![0] as boolean;
}

it("lets a page's srcdoc iframe load but keeps top-frame loads on the page itself", () => {
  vi.stubGlobal("IS_REACT_ACT_ENVIRONMENT", true);
  const root = createRoot(document.createElement("div"));
  onTestFinished(() => {
    act(() => root.unmount());
    vi.unstubAllGlobals();
  });
  act(() => root.render(<HtmlRenderWebView uri={pageUri} title="Report" nested />));

  expect(startsLoad({ url: "about:srcdoc", isTopFrame: false })).toBe(true);
  expect(startsLoad({ url: "https://example.com/embed", isTopFrame: false })).toBe(true);

  expect(startsLoad({ url: "about:srcdoc", isTopFrame: true })).toBe(false);
  expect(startsLoad({ url: "https://example.com/", isTopFrame: true })).toBe(false);
  expect(startsLoad({ url: `${pageUri}#bottom`, isTopFrame: true })).toBe(true);
});
