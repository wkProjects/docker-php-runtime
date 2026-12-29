# A stage of its own, so Dependabot updates the installer like the PHP image
FROM ghcr.io/mlocati/install-php-extensions:0.14.1@sha256:62387ec48bd0e92fb0f947b62e0132bfa63e3dfc0f5668d976eb22157700a462 AS extension-installer

# Pinned by digest, so a rebuild under the same tag (Debian security updates) arrives as a Dependabot pull request too;
# every build of main then opens pull requests in the apps (.github/runtime-update.sh)
# amd64/php instead of php: the same image, but new PHP versions are available there earlier (php: is only published
# after the images of the single architectures)
FROM amd64/php:8.5.14-apache@sha256:2df6cb54fcaaf81a867c9d3c016b904691644e818da658122d43df7bdb3798bf

COPY --from=extension-installer /usr/bin/install-php-extensions /usr/local/bin/

COPY php_extensions /etc/php_extensions
RUN install-php-extensions $(cat /etc/php_extensions)

COPY apache_modules /etc/apache_modules
RUN a2enmod $(cat /etc/apache_modules)

COPY php.ini $PHP_INI_DIR/conf.d/custom.ini

COPY apache-security.conf /etc/apache2/conf-available/zz-security.conf
RUN a2enconf zz-security

# The base image makes the document root writable for everyone (1777, owner www-data); the apps' files belong to root,
# so the web server can't change or add any
RUN chown root:root /var/www/html && chmod 755 /var/www/html

RUN apt-get update && apt-get -y install locales && \
    echo "de_DE ISO-8859-1" >>/etc/locale.gen && \
    echo "de_DE.UTF-8 UTF-8" >>/etc/locale.gen && \
    locale-gen de_DE de_DE.utf8 \
    && rm -rf /var/lib/apt/lists/*
