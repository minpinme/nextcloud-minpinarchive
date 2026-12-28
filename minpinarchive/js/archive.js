// SPDX-FileCopyrightText: 2026 MinPin
// SPDX-License-Identifier: AGPL-3.0-or-later

// Clarity only: the server refuses these actions whether or not this script runs.
(() => {
	const WELCOME = 'This is your read-only mail archive. Select a message to read it.'

	// Mail opens on the Priority inbox, which means nothing in an archive.
	const openInbox = () => {
		if (!/\/apps\/mail\/?$|\/box\/priority/.test(location.pathname)) return
		document.querySelector("#app-navigation-vue a[href*='/box/']:has(.home-outline-icon)")?.click()
	}

	// Mail's own text invites people to write a message.
	const fixWelcome = () => {
		const text = document.querySelector('.no-message-selected__text')
		if (text && text.textContent !== WELCOME) text.textContent = WELCOME
	}

	// AGPL section 13. The URL comes from appinfo/info.xml.
	const state = document.getElementById('initial-state-minpinarchive-source')
	const source = state ? JSON.parse(atob(state.value)) : ''
	const addSourceLink = () => {
		const navigation = document.getElementById('app-navigation-vue')
		if (!source || !navigation || navigation.querySelector('.minpinarchive-source')) return
		const link = document.createElement('a')
		link.className = 'minpinarchive-source'
		link.href = source
		link.target = '_blank'
		link.rel = 'noopener noreferrer'
		link.textContent = 'Source code'
		navigation.append(link)
	}

	const update = () => {
		openInbox()
		fixWelcome()
		addSourceLink()
	}
	new MutationObserver(update).observe(document.documentElement, { childList: true, subtree: true })
	update()

	// Shortcuts for refused actions. Mail's shortcut library acts on keydown for some keys and keyup for others.
	const refused = new Set(['c', 'delete'])
	const swallow = (event) => {
		if (event.ctrlKey || event.metaKey || event.altKey || !refused.has(event.key?.toLowerCase())) return
		if (event.target instanceof Element && event.target.closest('input, textarea, [contenteditable]')) return
		event.stopImmediatePropagation()
	}
	window.addEventListener('keydown', swallow, true)
	window.addEventListener('keyup', swallow, true)
})()
