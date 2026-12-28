# SPDX-FileCopyrightText: 2026 MinPin
# SPDX-License-Identifier: AGPL-3.0-or-later
#
# Carries the add-on and the Mail release it is tested with, for an init container that copies both
# into Nextcloud's custom_apps volume. See "Container image" in README.md.

# Alpine 3.24
ARG BASE=docker.io/library/alpine@sha256:f59abe656b692d901e184be3445e084786602108599d2a51d229c0f5a48c71bf

FROM ${BASE} AS mail
# Keep equal to tests/run.sh; tests/image.sh checks that.
ARG MAIL_VERSION=6.0.0
ARG MAIL_SHA256=d4ecd74ad21c975cbb4a38dedee2be9b3188198d0660646935c202441235235c
RUN wget -q -O /tmp/mail.tar.gz "https://github.com/nextcloud-releases/mail/releases/download/v$MAIL_VERSION/mail-v$MAIL_VERSION.tar.gz" \
	&& echo "$MAIL_SHA256  /tmp/mail.tar.gz" | sha256sum -c - \
	&& mkdir /apps && tar -xzf /tmp/mail.tar.gz -C /apps

FROM ${BASE}
# The <version> in minpinarchive/appinfo/info.xml, passed with --build-arg. The build fails if it is missing or differs.
ARG VERSION
LABEL org.opencontainers.image.title="minpinarchive" \
	org.opencontainers.image.source="https://github.com/minpinme/nextcloud-minpinarchive" \
	org.opencontainers.image.licenses="AGPL-3.0-or-later" \
	org.opencontainers.image.version="${VERSION}"
# Mail brings its licences in mail/LICENSES/.
COPY --from=mail /apps /apps
COPY minpinarchive /apps/minpinarchive
COPY LICENSE /apps/minpinarchive/LICENSE
RUN v=$(sed -n 's:.*<version>\(.*\)</version>.*:\1:p' /apps/minpinarchive/appinfo/info.xml) \
	&& { [ -n "$v" ] && [ "$VERSION" = "$v" ] || { echo "ERROR: build with --build-arg VERSION=$v" >&2; exit 1; }; }
COPY container/install.sh /usr/local/bin/install-apps
RUN chmod -R a+rX,u+w,go-w /apps && chmod 0755 /usr/local/bin/install-apps
USER 33:33
ENTRYPOINT ["/usr/local/bin/install-apps"]
CMD ["/custom_apps"]
