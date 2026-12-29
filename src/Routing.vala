/*
 * SPDX-License-Identifier: GPL-3.0-or-later
 * SPDX-FileCopyrightText: 2026 Orbylis Desktop Project
 */

/**
 * Where a report goes.
 *
 * Components built by Orbylis Desktop advertise a bugtracker inside the orbylis-desktop GitHub organisation, but those
 * repositories have Issues disabled: their reports are filed on the central tracker. So is every report an AI helped
 * write, whatever the component. Only a report written by hand about somebody else's app goes to that app's own tracker.
 */
namespace Feedback.Routing {
    public const string CENTRAL_REPO = "orbylis/issues";
    private const string ORBYLIS_ORG_PREFIX = "https://github.com/orbylis/";
    public const string CENTRAL_URL = "https://github.com/orbylis/issues/issues";

    public bool goes_to_central (string bugtracker_url, bool ai_assisted) {
        return ai_assisted || bugtracker_url.has_prefix (ORBYLIS_ORG_PREFIX);
    }
}
