<?php

// SPDX-FileCopyrightText: 2026 MinPin
// SPDX-License-Identifier: AGPL-3.0-or-later

// Fake mail server: IMAP on 2143, ManageSieve on 4190. Logs every line it is sent, including decoded
// SASL credentials, and refuses the login.
$servers = ['IMAP' => stream_socket_server('tcp://0.0.0.0:2143'), 'SIEVE' => stream_socket_server('tcp://0.0.0.0:4190')];
$decode = static fn (string $sasl): string => str_replace("\0", '|', (string)base64_decode($sasl));
while (true) {
	$ready = $servers;
	$none = null;
	stream_select($ready, $none, $none, null);
	$sieve = isset($ready['SIEVE']);
	$client = @stream_socket_accept(reset($ready), 1);
	if (!$client) {
		continue;
	}
	error_log('SINK connected' . ($sieve ? ' sieve' : ''));
	stream_set_timeout($client, 5);
	$greeting = "\"IMPLEMENTATION\" \"sink\"\r\n\"SASL\" \"PLAIN\"\r\n\"SIEVE\" \"fileinto\"\r\n\"VERSION\" \"1.0\"\r\nOK\r\n";
	fwrite($client, $sieve ? $greeting : "* OK [CAPABILITY IMAP4rev1 AUTH=PLAIN] sink\r\n");
	while (($line = fgets($client)) !== false) {
		$line = trim($line);
		error_log("SINK got: $line");
		if ($sieve) {
			if (preg_match('/^AUTHENTICATE "PLAIN" "([^"]*)"/i', $line, $match)) {
				error_log('SINK sasl decoded: ' . $decode($match[1]));
			}
			fwrite($client, stripos($line, 'CAPABILITY') === 0 ? $greeting : "NO\r\n");
			continue;
		}
		$tag = explode(' ', $line)[0];
		if (stripos($line, 'AUTHENTICATE') !== false) {
			$words = explode(' ', $line);
			$response = $words[3] ?? null;
			if ($response === null) {
				fwrite($client, "+ \r\n");
				$response = trim((string)fgets($client));
			}
			error_log('SINK sasl decoded: ' . $decode($response));
			fwrite($client, "$tag NO no\r\n");
		} elseif (stripos($line, 'LOGIN') !== false) {
			fwrite($client, "$tag NO no\r\n");
		} elseif (stripos($line, 'LOGOUT') !== false) {
			fwrite($client, "* BYE\r\n$tag OK\r\n");
			break;
		} else {
			fwrite($client, "* CAPABILITY IMAP4rev1 AUTH=PLAIN\r\n$tag OK done\r\n");
		}
	}
	fclose($client);
}
