package group.zn.reading.accessibilityprobe;

import android.accessibilityservice.AccessibilityService;
import android.accessibilityservice.AccessibilityServiceInfo;
import android.app.Activity;
import android.app.Instrumentation;
import android.app.UiAutomation;
import android.graphics.Rect;
import android.os.Bundle;
import android.os.SystemClock;
import android.view.InputDevice;
import android.view.MotionEvent;
import android.view.ViewConfiguration;
import android.view.accessibility.AccessibilityNodeInfo;
import android.view.accessibility.AccessibilityWindowInfo;

import org.json.JSONArray;
import org.json.JSONObject;

import java.util.function.Predicate;

public final class ReadingAccessibilityProbe extends Instrumentation {
  private static final String APP = "group.zn.xianyushengxi";
  private static final String ACCEPTANCE_APP = APP + ".lexiconacceptance";
  private static final String SEARCH = "Search by target word";
  private static final String MATCHING_TARGETS = "Target words · transfer · platform · wait";
  private static final String FIRST_PARAGRAPH = "Read paragraph 1 aloud";
  private static final String THIRD_PARAGRAPH = "Read paragraph 3 aloud";
  private static final String SHOW_TRANSLATION = "Show translation for paragraph 3";
  private static final String HIDE_TRANSLATION = "Hide translation for paragraph 3";
  private static final String TRANSLATION = "通知说在四号站台换乘并等候。";
  private static final String[] EVIDENCE = {
      "The notice says to", "transfer", "at", "platform", "four and", "wait", ".",
  };
  private static final String QUESTION = "Where should you transfer?";
  private static final String ANSWER = "At platform four.";
  private static final String GO_TO_EVIDENCE = "Go to the passage evidence";
  private final JSONArray actions = new JSONArray();
  private UiAutomation automation;
  private String appPackage;
  private int minimumSize;
  private int forwardScrolls;
  private int systemOverlayWaits;
  private boolean verifyInput;

  @Override
  public void onCreate(Bundle arguments) {
    super.onCreate(arguments);
    appPackage = arguments == null ? APP : arguments.getString("readingPackage", APP);
    verifyInput = arguments != null && "true".equals(arguments.getString("readingInput"));
    start();
  }

  @Override
  public void onStart() {
    Bundle result = new Bundle();
    try {
      require(APP.equals(appPackage) || ACCEPTANCE_APP.equals(appPackage),
          "Unexpected reader application package");
      automation = getUiAutomation(UiAutomation.FLAG_DONT_SUPPRESS_ACCESSIBILITY_SERVICES);
      if (verifyInput) {
        AccessibilityServiceInfo info = automation.getServiceInfo();
        info.flags |= AccessibilityServiceInfo.FLAG_RETRIEVE_INTERACTIVE_WINDOWS;
        automation.setServiceInfo(info);
      }
      int density = getContext().getResources().getConfiguration().densityDpi;
      minimumSize = (int) Math.ceil(48 * density / 160.0);
      require(density == 320, "Expected the 2x emulator density");
      exerciseReader();
      result.putString("readingAccessibilityJson", new JSONObject()
          .put("package", appPackage)
          .put("densityDpi", density)
          .put("minimumTouchPixels", minimumSize)
          .put("forwardScrolls", forwardScrolls)
          .put("systemOverlayWaits", systemOverlayWaits)
          .put("actions", actions)
          .toString());
      finish(Activity.RESULT_OK, result);
    } catch (Exception | AssertionError failure) {
      result.putString("failure", failure.toString());
      result.putString("completedActions", actions.toString());
      StringBuilder tree = new StringBuilder();
      describe(root(), tree);
      result.putString("nativeTree", tree.toString());
      StringBuilder keyboardTree = new StringBuilder();
      describe(imeRoot(), keyboardTree);
      result.putString("keyboardTree", keyboardTree.toString());
      finish(Activity.RESULT_CANCELED, result);
    }
  }

  private void exerciseReader() throws Exception {
    String library = "My reading materials";
    waitFor(library, node -> node.isVisibleToUser() && matches(node, library), 55000);
    click(library);
    if (verifyInput) {
      waitFor(library, node -> node.isVisibleToUser() && matches(node, library)
          && !supports(node, AccessibilityNodeInfo.ACTION_CLICK));
      openFilteredMaterial();
    } else {
      click("Continue reading Station transfer");
    }
    awaitLabel("Station transfer");
    seek(FIRST_PARAGRAPH);
    focus(FIRST_PARAGRAPH);
    seek(THIRD_PARAGRAPH);
    focus(THIRD_PARAGRAPH);
    seek(SHOW_TRANSLATION);
    absent(TRANSLATION);
    click(SHOW_TRANSLATION);
    seek(TRANSLATION);
    click(HIDE_TRANSLATION);
    awaitLabel(SHOW_TRANSLATION);
    absent(TRANSLATION);
    click(SHOW_TRANSLATION);
    seek(TRANSLATION);

    String targets = "Target words, Collapsed";
    seek(targets);
    click(targets);
    String target = "transfer\nchange trains\nStation words";
    seek(target);
    click(target);
    awaitLabel("transfer");
    awaitLabel("change trains");
    awaitLabel("Station words");
    click("Mark as unfamiliar");
    awaitLabel(target);
    verifyDeletedSourceReplay();

    String selfCheck = "Reading self-check, Collapsed";
    seek(selfCheck);
    click(selfCheck);
    seek(QUESTION);
    seek("Reveal answer");
    absent(ANSWER);
    absent(GO_TO_EVIDENCE);
    click("Reveal answer");
    seek(ANSWER);
    click("Hide answer");
    awaitLabel("Reveal answer");
    absent(ANSWER);
    absent(GO_TO_EVIDENCE);
    click("Reveal answer");
    seek(GO_TO_EVIDENCE);
    click(GO_TO_EVIDENCE);
    verifyEvidence();
    if (verifyInput) verifySelectionClipboard();
  }

  private void verifyDeletedSourceReplay() throws Exception {
    String preview = "Practice preview · 0 words";
    seek("Practice marked words");
    click("Practice marked words");
    awaitLabel(preview);
    awaitLabel("transfer · change trains · Station words");
    AccessibilityNodeInfo launch = awaitLabel("Open practice");
    require(!launch.isEnabled() && !supports(launch, AccessibilityNodeInfo.ACTION_CLICK),
        "Deleted source must not enable a practice launch");
    click("Cancel");
    absent(preview);
    actions.put(new JSONObject().put("action", "deletedSourceReplay")
        .put("candidateCount", 0).put("launchEnabled", false));
  }

  private void openFilteredMaterial() throws Exception {
    touch(searchField(), 55);
    String imePackage = imeKey("z").getPackageName().toString();
    pressIme("z");
    awaitSearchValue("z");
    dismissIme();
    seek("No materials match this view.");
    actions.put(new JSONObject().put("action", "imeSearch").put("package", imePackage)
        .put("query", "z").put("matchingMaterial", false));

    touch(searchField(), 55);
    pressIme("Delete");
    awaitSearchValue("");
    for (String letter : new String[] {"p", "l", "a"}) pressIme(letter);
    awaitSearchValue("pla");
    dismissIme();
    AccessibilityNodeInfo result = seekNode("filtered Station transfer", node -> {
      String description = labelOf(node.getContentDescription());
      return description.startsWith("Station transfer\n") && description.contains(MATCHING_TARGETS);
    });
    requireAction(result, AccessibilityNodeInfo.ACTION_CLICK, "filtered Station transfer");
    actions.put(new JSONObject().put("action", "imeSearch").put("package", imePackage)
        .put("query", "pla").put("matchingMaterial", true).put("opened", "Station transfer"));
  }

  private void verifySelectionClipboard() throws Exception {
    int holdMillis = ViewConfiguration.getLongPressTimeout() + 250;
    touch(awaitLabel("at"), holdMillis);
    requireAction(awaitLabel("Copy"), AccessibilityNodeInfo.ACTION_CLICK, "selected passage text");
    click("Back");
    AccessibilityNodeInfo editor = awaitSearchValue("pla");
    touch(editor, 55);
    for (int index = 0; index < 3; index++) pressIme("Delete");
    awaitSearchValue("");
    AccessibilityNodeInfo pasteItem = imeKey("Paste item");
    AccessibilityNodeInfo clipboard = pasteItem.getParent();
    require(clipboard != null && find(clipboard, node -> matches(node, "at")) != null,
        "Keyboard clipboard does not contain the passage selection");
    touch(clipboard, 55);
    awaitSearchValue("at");
    dismissIme();
    actions.put(new JSONObject().put("action", "copyAndPaste").put("pasted", "at")
        .put("keyboardPackage", pasteItem.getPackageName().toString())
        .put("longPressMillis", holdMillis).put("searchRestored", true));
  }

  private AccessibilityNodeInfo searchField() {
    return waitFor(SEARCH, node -> isSearchField(node) && node.isVisibleToUser());
  }

  private AccessibilityNodeInfo awaitSearchValue(String expected) {
    return waitFor("search value: " + expected, node -> isSearchField(node) && node.isVisibleToUser()
        && expected.equalsIgnoreCase(labelOf(node.getText())));
  }

  private static boolean isSearchField(AccessibilityNodeInfo node) {
    return "android.widget.EditText".equals(labelOf(node.getClassName()));
  }

  private AccessibilityNodeInfo imeRoot() {
    if (automation == null) return null;
    for (AccessibilityWindowInfo window : automation.getWindows()) {
      if (window.getType() == AccessibilityWindowInfo.TYPE_INPUT_METHOD) return window.getRoot();
    }
    return null;
  }

  private AccessibilityNodeInfo imeKey(String key) {
    long deadline = SystemClock.uptimeMillis() + 12000;
    do {
      AccessibilityNodeInfo result = find(imeRoot(), node -> node.isVisibleToUser()
          && (key.equalsIgnoreCase(labelOf(node.getText()))
              || key.equalsIgnoreCase(labelOf(node.getContentDescription()))
              || (key.equals("Delete") && matches(node, "Backspace"))));
      if (result != null) return result;
      SystemClock.sleep(150);
    } while (SystemClock.uptimeMillis() < deadline);
    throw new AssertionError("Missing system keyboard key: " + key);
  }

  private void pressIme(String key) {
    touch(imeKey(key), 55);
    SystemClock.sleep(140);
  }

  private void dismissIme() {
    require(imeRoot() != null, "Expected a visible Android input method");
    require(automation.performGlobalAction(AccessibilityService.GLOBAL_ACTION_BACK), "Android Back rejected");
    long deadline = SystemClock.uptimeMillis() + 5000;
    while (imeRoot() != null && SystemClock.uptimeMillis() < deadline) SystemClock.sleep(150);
    require(imeRoot() == null, "Android Back did not dismiss the keyboard");
    searchField();
  }

  private void touch(AccessibilityNodeInfo node, int holdMillis) {
    Rect area = bounds(node);
    require(area.width() > 0 && area.height() > 0, "Touch target is outside the screen");
    if (systemOverlayCovers(node, area)) {
      systemOverlayWaits++;
      long deadline = SystemClock.uptimeMillis() + 12000;
      do {
        SystemClock.sleep(150);
        require(node.refresh(), "Touch target disappeared while a system overlay was visible");
        area = bounds(node);
      } while (SystemClock.uptimeMillis() < deadline && systemOverlayCovers(node, area));
      require(!systemOverlayCovers(node, area), "A system overlay blocks the touchscreen target");
    }
    long down = SystemClock.uptimeMillis();
    injectTouch(down, down, MotionEvent.ACTION_DOWN, area);
    SystemClock.sleep(holdMillis);
    injectTouch(down, SystemClock.uptimeMillis(), MotionEvent.ACTION_UP, area);
  }

  private boolean systemOverlayCovers(AccessibilityNodeInfo node, Rect target) {
    AccessibilityWindowInfo owner = node.getWindow();
    if (owner == null) return false;
    for (AccessibilityWindowInfo window : automation.getWindows()) {
      if (window.getType() != AccessibilityWindowInfo.TYPE_SYSTEM || window.getLayer() <= owner.getLayer()) {
        continue;
      }
      Rect overlay = new Rect();
      window.getBoundsInScreen(overlay);
      if (overlay.contains(target.centerX(), target.centerY())) return true;
    }
    return false;
  }

  private void injectTouch(long down, long time, int action, Rect area) {
    MotionEvent.PointerProperties pointer = new MotionEvent.PointerProperties();
    pointer.id = 0;
    // Flutter's touch-selection toolbar requires a finger or stylus pointer kind.
    pointer.toolType = MotionEvent.TOOL_TYPE_FINGER;
    MotionEvent.PointerCoords position = new MotionEvent.PointerCoords();
    position.x = area.exactCenterX();
    position.y = area.exactCenterY();
    position.pressure = action == MotionEvent.ACTION_UP ? 0f : 1f;
    position.size = 1f;
    MotionEvent event = MotionEvent.obtain(down, time, action, 1,
        new MotionEvent.PointerProperties[] {pointer}, new MotionEvent.PointerCoords[] {position},
        0, 0, 1f, 1f, 0, 0, InputDevice.SOURCE_TOUCHSCREEN, 0);
    try {
      require(automation.injectInputEvent(event, true), "Android rejected touchscreen input");
    } finally {
      event.recycle();
    }
  }

  private void verifyEvidence() throws Exception {
    AccessibilityNodeInfo opening = awaitLabel(EVIDENCE[0]);
    AccessibilityNodeInfo paragraph = opening.getParent();
    require(paragraph != null && paragraph.getChildCount() == EVIDENCE.length,
        "Expected the full evidence paragraph in the active window");
    JSONArray fragments = new JSONArray();
    for (int index = 0; index < EVIDENCE.length; index++) {
      AccessibilityNodeInfo fragment = paragraph.getChild(index);
      String label = EVIDENCE[index];
      require(fragment != null && fragment.isVisibleToUser() && matches(fragment, label),
          "Missing evidence fragment: " + label);
      if (index == 1 || index == 3 || index == 5) {
        require(supports(fragment, AccessibilityNodeInfo.ACTION_CLICK), "Missing inline action: " + label);
      }
      fragments.put(label);
    }
    int top = bounds(paragraph).top;
    require(top >= 0 && top <= 320, "Evidence away from the viewport top");
    actions.put(new JSONObject().put("action", "evidence").put("topPx", top).put("fragments", fragments));
  }

  private void click(String label) throws Exception {
    AccessibilityNodeInfo node = fullTarget(label);
    Rect bounds = bounds(node);
    requireAction(node, AccessibilityNodeInfo.ACTION_CLICK, label);
    actions.put(new JSONObject().put("action", "click").put("label", label)
        .put("widthPx", bounds.width()).put("heightPx", bounds.height()));
    SystemClock.sleep(400);
  }

  private void focus(String label) throws Exception {
    AccessibilityNodeInfo node = fullTarget(label);
    require(supports(node, AccessibilityNodeInfo.ACTION_CLICK), "Expected a button for " + label);
    if (!node.isAccessibilityFocused()) {
      requireAction(node, AccessibilityNodeInfo.ACTION_ACCESSIBILITY_FOCUS, label);
    }
    waitFor(label, candidate -> matches(candidate, label) && candidate.isAccessibilityFocused());
    Rect bounds = bounds(node);
    actions.put(new JSONObject().put("action", "focus").put("label", label)
        .put("widthPx", bounds.width()).put("heightPx", bounds.height()));
  }

  private AccessibilityNodeInfo fullTarget(String label) {
    AccessibilityNodeInfo node = awaitLabel(label);
    Rect rectangle = bounds(node);
    if (rectangle.height() < minimumSize) {
      // Android clips node bounds to the scroll viewport.
      for (AccessibilityNodeInfo parent = node.getParent(); parent != null; parent = parent.getParent()) {
        if (!parent.isScrollable()) continue;
        Rect viewport = bounds(parent);
        if (rectangle.top == viewport.top && supports(parent, AccessibilityNodeInfo.ACTION_SCROLL_BACKWARD)) {
          scroll(parent, AccessibilityNodeInfo.ACTION_SCROLL_BACKWARD, label);
        } else if (rectangle.bottom == viewport.bottom && supports(parent, AccessibilityNodeInfo.ACTION_SCROLL_FORWARD)) {
          scroll(parent, AccessibilityNodeInfo.ACTION_SCROLL_FORWARD, label);
        }
        node = awaitLabel(label);
        rectangle = bounds(node);
        break;
      }
    }
    require(rectangle.width() >= minimumSize && rectangle.height() >= minimumSize,
        "Small accessibility target " + label + " " + rectangle);
    return node;
  }

  private void seek(String label) {
    seekNode(label, candidate -> matches(candidate, label));
  }

  private AccessibilityNodeInfo seekNode(String label, Predicate<AccessibilityNodeInfo> predicate) {
    for (int action : new int[] {AccessibilityNodeInfo.ACTION_SCROLL_FORWARD,
        AccessibilityNodeInfo.ACTION_SCROLL_BACKWARD}) {
      for (int step = 0; step < 14; step++) {
        AccessibilityNodeInfo root = root();
        AccessibilityNodeInfo match = find(root, candidate -> candidate.isVisibleToUser() && predicate.test(candidate));
        if (match != null) return match;
        AccessibilityNodeInfo scrollable = find(root, candidate ->
            candidate.isVisibleToUser() && supports(candidate, action));
        if (scrollable == null) break;
        scroll(scrollable, action, label);
      }
    }
    throw new AssertionError("Could not find via accessibility scroll: " + label);
  }

  private void scroll(AccessibilityNodeInfo scrollable, int action, String label) {
    requireAction(scrollable, action, "scroll toward " + label);
    if (action == AccessibilityNodeInfo.ACTION_SCROLL_FORWARD) forwardScrolls++;
    SystemClock.sleep(420);
  }

  private void absent(String label) throws Exception {
    AccessibilityNodeInfo root = root();
    require(root != null, "Reading app window is missing");
    require(find(root, candidate -> matches(candidate, label)) == null, "Exposed early: " + label);
    actions.put(new JSONObject().put("action", "absent").put("label", label));
  }

  private AccessibilityNodeInfo awaitLabel(String label) {
    return waitFor(label, candidate -> candidate.isVisibleToUser() && matches(candidate, label));
  }

  private AccessibilityNodeInfo waitFor(String label, Predicate<AccessibilityNodeInfo> predicate) {
    return waitFor(label, predicate, 6000);
  }

  private AccessibilityNodeInfo waitFor(String label, Predicate<AccessibilityNodeInfo> predicate,
      long timeoutMillis) {
    long deadline = SystemClock.uptimeMillis() + timeoutMillis;
    do {
      AccessibilityNodeInfo node = find(root(), predicate);
      if (node != null) return node;
      SystemClock.sleep(150);
    } while (SystemClock.uptimeMillis() < deadline);
    throw new AssertionError("Missing visible accessibility node: " + label);
  }

  private AccessibilityNodeInfo root() {
    AccessibilityNodeInfo root = automation == null ? null : automation.getRootInActiveWindow();
    return root != null && appPackage.contentEquals(root.getPackageName()) ? root : null;
  }

  private static boolean matches(AccessibilityNodeInfo node, String label) {
    return label.equals(labelOf(node.getText())) || label.equals(labelOf(node.getContentDescription()));
  }

  private static String labelOf(CharSequence value) {
    return value == null ? "" : value.toString().replaceAll("[\\u200E\\u200F\\u202A-\\u202E]", "").trim();
  }

  private static AccessibilityNodeInfo find(AccessibilityNodeInfo node,
      Predicate<AccessibilityNodeInfo> predicate) {
    if (node == null || predicate.test(node)) return node;
    for (int index = 0; index < node.getChildCount(); index++) {
      AccessibilityNodeInfo found = find(node.getChild(index), predicate);
      if (found != null) return found;
    }
    return null;
  }

  private static Rect bounds(AccessibilityNodeInfo node) {
    Rect rectangle = new Rect();
    node.getBoundsInScreen(rectangle);
    return rectangle;
  }

  private static boolean supports(AccessibilityNodeInfo node, int action) {
    return node.getActionList().stream().anyMatch(candidate -> candidate.getId() == action);
  }

  private static void requireAction(AccessibilityNodeInfo node, int action, String label) {
    require(supports(node, action) && node.performAction(action),
        "Missing or rejected accessibility action " + action + " for " + label);
  }

  private static void require(boolean condition, String message) {
    if (!condition) throw new AssertionError(message);
  }

  private static void describe(AccessibilityNodeInfo node, StringBuilder tree) {
    if (node == null || tree.length() > 16000) return;
    tree.append(bounds(node)).append(' ').append(node.getClassName())
        .append(" visible=").append(node.isVisibleToUser())
        .append(" text=").append(labelOf(node.getText()).replace('\n', '|'))
        .append(" description=").append(labelOf(node.getContentDescription()).replace('\n', '|'))
        .append(' ').append(node.getActionList()).append('\n');
    for (int index = 0; index < node.getChildCount(); index++) describe(node.getChild(index), tree);
  }
}
