# A stage of its own, so Dependabot updates the installer like the PHP image
FROM mlocati/php-extension-installer:2.13.4 AS extension-installer

FROM php:8.5.13-apache

COPY --from=extension-installer /usr/bin/install-php-extensions /usr/local/bin/

COPY php_extensions /etc/php_extensions
RUN install-php-extensions $(cat /etc/php_extensions)

COPY apache_modules /etc/apache_modules
RUN a2enmod $(cat /etc/apache_modules)

COPY php.ini $PHP_INI_DIR/conf.d/custom.ini

RUN apt-get update && apt-get -y install locales && \
    echo "de_DE ISO-8859-1" >>/etc/locale.gen && \
    echo "de_DE.UTF-8 UTF-8" >>/etc/locale.gen && \
    locale-gen de_DE de_DE.utf8 \
    && rm -rf /var/lib/apt/lists/*
