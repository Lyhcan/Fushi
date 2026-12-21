package app.fushi.reader;

import android.app.Activity;
import android.app.AlertDialog;
import android.content.Intent;
import android.content.res.Configuration;
import android.net.Uri;
import android.os.Bundle;

/// Universal `ACTION_CREATE_SHORTCUT` picker for Key Mapper ("Launch app shortcut"),
/// Samsung Routines, and launchers.
///
/// Android's `LauncherApps` API blocks third-party apps like Key Mapper from reading
/// static/dynamic launcher shortcuts directly. Exposing this lightweight native picker
/// lets users bind any Fushi deep link without root or manual URI typing, while
/// keeping Fushi (`fushi://`) and Fushi Bench (`fushi-bench://`) strictly isolated via
/// `R.string.fushi_deep_link_scheme`, `setPackage(getPackageName())`, and explicit
/// `MainActivity.class` targeting.
public final class FushiShortcutPickerActivity extends Activity {
    private static final class Entry {
        final String route;
        final int labelRes;
        final int iconRes;

        Entry(String route, int labelRes, int iconRes) {
            this.route = route;
            this.labelRes = labelRes;
            this.iconRes = iconRes;
        }
    }

    private static final Entry[] ENTRIES = new Entry[] {
        new Entry("stremio", R.string.shortcut_label_stremio, R.drawable.ic_shortcut_stremio),
        new Entry("reader/last", R.string.shortcut_label_last_book, R.drawable.ic_shortcut_last_book),
        new Entry("video/last", R.string.shortcut_label_last_video, R.drawable.ic_shortcut_last_video),
        new Entry("manga/last", R.string.shortcut_label_last_manga, R.drawable.ic_shortcut_manga),
        new Entry("dictionaries", R.string.shortcut_label_dictionaries, R.drawable.ic_shortcut_lookup),
        new Entry("videos", R.string.shortcut_label_videos, R.drawable.ic_shortcut_video),
        new Entry("video/library", R.string.shortcut_label_video_library, R.drawable.ic_shortcut_video),
        new Entry("video/online", R.string.shortcut_label_video_online, R.drawable.ic_shortcut_video),
        new Entry("books", R.string.shortcut_label_books, R.drawable.ic_shortcut_books),
        new Entry("manga", R.string.shortcut_label_manga, R.drawable.ic_shortcut_manga),
        new Entry("music", R.string.shortcut_label_music, R.drawable.ic_shortcut_video),
        new Entry("browse", R.string.shortcut_label_browse, R.drawable.ic_shortcut_lookup),
        new Entry("browse/downloads", R.string.shortcut_label_downloads, R.drawable.ic_shortcut_lookup),
        new Entry("browser", R.string.shortcut_label_browser, R.drawable.ic_shortcut_lookup),
        new Entry("review", R.string.shortcut_label_review, R.drawable.ic_shortcut_books),
        new Entry("home", R.string.shortcut_label_home, R.drawable.ic_shortcut_books),
        new Entry("settings", R.string.shortcut_label_settings, R.drawable.ic_shortcut_lookup),
    };

    private boolean finishedWithResult = false;

    @Override
    protected void onCreate(Bundle savedInstanceState) {
        super.onCreate(savedInstanceState);

        final CharSequence[] labels = new CharSequence[ENTRIES.length];
        for (int i = 0; i < ENTRIES.length; i++) {
            labels[i] = getString(ENTRIES[i].labelRes);
        }

        final boolean isNight =
            (getResources().getConfiguration().uiMode & Configuration.UI_MODE_NIGHT_MASK)
                == Configuration.UI_MODE_NIGHT_YES;
        final int dialogTheme = isNight
            ? android.R.style.Theme_DeviceDefault_Dialog_Alert
            : android.R.style.Theme_DeviceDefault_Light_Dialog_Alert;

        new AlertDialog.Builder(this, dialogTheme)
            .setTitle(R.string.shortcut_picker_title)
            .setItems(labels, (dialog, which) -> returnShortcut(ENTRIES[which], labels[which].toString()))
            .setNegativeButton(android.R.string.cancel, (dialog, which) -> cancelAndFinish())
            .setOnCancelListener(dialog -> cancelAndFinish())
            .setOnDismissListener(dialog -> {
                if (!finishedWithResult) {
                    setResult(RESULT_CANCELED);
                    finish();
                }
            })
            .show();
    }

    @SuppressWarnings("deprecation")
    private void returnShortcut(Entry entry, String label) {
        finishedWithResult = true;
        final String scheme = getString(R.string.fushi_deep_link_scheme);
        final Intent target = new Intent(Intent.ACTION_VIEW, Uri.parse(scheme + "://" + entry.route))
            .setPackage(getPackageName())
            .setClass(this, MainActivity.class)
            .addFlags(
                Intent.FLAG_ACTIVITY_NEW_TASK
                    | Intent.FLAG_ACTIVITY_CLEAR_TOP
                    | Intent.FLAG_ACTIVITY_SINGLE_TOP);

        final Intent result = new Intent();
        result.putExtra(Intent.EXTRA_SHORTCUT_INTENT, target);
        result.putExtra(Intent.EXTRA_SHORTCUT_NAME, label);
        result.putExtra(
            Intent.EXTRA_SHORTCUT_ICON_RESOURCE,
            Intent.ShortcutIconResource.fromContext(this, entry.iconRes));
        setResult(RESULT_OK, result);
        finish();
    }

    private void cancelAndFinish() {
        finishedWithResult = true;
        setResult(RESULT_CANCELED);
        finish();
    }
}
