//! The OS window title follows the page the window shows, so the macOS Window menu, ⌘` and
//! Mission Control (and the Windows/Linux taskbar, and the browser tab on the web) can tell a
//! window's sessions apart: a session's title (as its tab reads it), "Automations", "Settings",
//! and the app's name for Home and a new-session draft. The popped-out Settings window keeps its
//! own title (`settings_window::window_title`) and plugin windows set theirs.

use opencode_kernel::{Feature, KernelBuilder, Slot};
use rune::{Tracked, Tx};

use crate::{App, Route};

/// What the title was last computed from: each read cell's `(id, version)` (an id changes when a
/// server switch swaps the window's `sessions` in) plus the locale and whether Settings covers the
/// page. The title is recomputed only when this moves, and set only when it changes.
#[derive(Clone, Copy, PartialEq, Eq)]
struct Stamp {
    route: (u64, u64),
    sessions: (u64, u64),
    tabs: (u64, u64),
    locale: usize,
    settings: bool,
}

#[derive(Default)]
struct WindowTitle {
    stamp: Option<Stamp>,
    applied: String,
}

static WINDOW_TITLE: Slot<WindowTitle> = Slot::new();

pub struct WindowTitleFeature;

impl Feature<App> for WindowTitleFeature {
    fn id(&self) -> &'static str {
        "feature.window-title"
    }

    fn register(&self, builder: &mut KernelBuilder<App>) {
        builder.register_slot(&WINDOW_TITLE);
        // Precaution: runs after the landing route for this frame is chosen.
        builder.schedule(crate::tick::stage::REACT_SHELL, "window_title.poll", |s, _, tx| poll(s, tx)).after("session.landing");
    }
}

fn poll(s: &mut App, tx: &mut Tx) -> bool {
    if s.window.is_settings() {
        return false;
    }
    let stamp = Stamp {
        route: (Tracked::id(&s.route), Tracked::version(&s.route)),
        sessions: (Tracked::id(&s.sessions), Tracked::version(&s.sessions)),
        tabs: (Tracked::id(&s.tabs), Tracked::version(&s.tabs)),
        locale: opencode_i18n::I18N.locale(),
        settings: s.settings_open(),
    };
    if s.kernel.slots.untracked(&WINDOW_TITLE).stamp == Some(stamp) {
        return false;
    }
    let title = title(s, stamp.settings);
    let state = s.kernel.slots.get_mut(&WINDOW_TITLE);
    state.stamp = Some(stamp);
    if state.applied != title {
        tx.set_title(title.clone());
        state.applied = title;
    }
    false
}

fn title(s: &App, settings: bool) -> String {
    let app = crate::launch::window_title();
    let page = if settings {
        Some(std::borrow::Cow::Borrowed(opencode_i18n::t!("sidebar.settings")))
    } else {
        match Tracked::untracked(&s.route) {
            Route::Session { id, .. } => {
                let saved = Tracked::untracked(&s.tabs).iter().find(|t| !t.is_draft() && t.id == *id).map(|t| t.title.as_str());
                let raw = s.session_untracked(id).map(|i| &*i.title).or(saved).unwrap_or_default();
                Some(crate::tabs::tab_title_cow(raw))
            }
            Route::Automations => Some(std::borrow::Cow::Borrowed(opencode_i18n::t!("automations.title"))),
            Route::Home | Route::Draft(_) => None,
        }
    };
    match page {
        // macOS shows the app's name in the menu bar and beside each window in Mission Control,
        // so a document window's title is the document's name alone.
        Some(page) if cfg!(target_os = "macos") => page.into_owned(),
        // Taskbars and browser tabs show the title alone: name the app after the page.
        Some(page) => [&*page, " - ", app].concat(),
        None => app.to_owned(),
    }
}
