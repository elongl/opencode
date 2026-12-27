//! Group by Project's group order (the Projects sidebar's too): one order every window shares
//! (`sidebar.groupOrder` in the global store), changes carried live to the other windows. Before
//! it was shared, each window kept its own (`groups` in its `sidebar.sections` row); with no
//! shared order yet, the first window to open adopts the one it kept.

use super::{GLOBAL, state, state_mut};
use crate::App;

const ROW: &str = "sidebar.groupOrder";

/// The shared order, else `own` (the window's pre-shared order), which becomes the shared one.
pub(super) fn restore(own: Vec<String>) -> Vec<String> {
    let Some(shared) = crate::storage::json(GLOBAL, ROW) else {
        if !own.is_empty() && crate::attended() {
            crate::storage::set_json(GLOBAL, ROW, &serde_json::json!({ "groups": own }));
        }
        return own;
    };
    shared["groups"].as_array().map(|a| a.iter().filter_map(|g| g.as_str().map(str::to_owned)).collect()).unwrap_or_default()
}

pub(super) fn save(s: &App) {
    if s.persists() {
        crate::storage::set_json(GLOBAL, ROW, &serde_json::json!({ "groups": state(s).group_order }));
    }
    crate::windows::sync_group_order(&s.window.id, &state(s).group_order);
}

/// Another window reordered the groups: this one shows `order`, its tabs in the list's order.
/// Whether anything changed.
pub fn adopt(s: &mut App, order: Vec<String>) -> bool {
    if state(s).group_order == order {
        return false;
    }
    state_mut(s).group_order = order;
    super::arrange_listed(s);
    true
}
