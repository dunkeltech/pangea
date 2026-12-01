// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Jan Gehring
//
// This file is part of Pangea. See the LICENSE file for details.

import SwiftUI

/// Maps two persisted visibility flags (`sidebarVisible` and
/// `contentListVisible`) onto `NavigationSplitViewVisibility` so the user can
/// either collapse just the filter sidebar or collapse both left columns to
/// focus on the active note / whiteboard.
struct OverviewLayoutState: Equatable {
    var sidebarVisible: Bool = true
    var contentListVisible: Bool = true

    var visibility: NavigationSplitViewVisibility {
        if !contentListVisible {
            return .detailOnly
        }
        return sidebarVisible ? .all : .doubleColumn
    }

    mutating func toggleSidebar() {
        if !contentListVisible {
            contentListVisible = true
            sidebarVisible = true
        } else {
            sidebarVisible.toggle()
        }
    }

    mutating func toggleContentList() {
        contentListVisible.toggle()
    }

    mutating func apply(_ visibility: NavigationSplitViewVisibility) {
        switch visibility {
        case .all:
            sidebarVisible = true
            contentListVisible = true
        case .doubleColumn:
            sidebarVisible = false
            contentListVisible = true
        case .detailOnly:
            contentListVisible = false
        default:
            break
        }
    }
}
