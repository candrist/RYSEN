# syntax=docker/dockerfile:1
FROM php:8.4-apache-bookworm

ADD --checksum=sha256:cf44093202f67828896ec1f90a5915b5233aba97c9e0b204fbd5bbb83e00fbf9 \
    https://codeload.github.com/ShaYmez/RYSEN-MONITOR/tar.gz/5c4832d0f15bafb8b8608b848622c8052b702339 /tmp/monitor.tar.gz

RUN docker-php-ext-install mysqli \
    && groupadd --gid 54000 rysen \
    && usermod --append --groups rysen www-data \
    && mkdir -p /tmp/monitor /etc/rysen /usr/local/share/doc/rysen-dashboard \
    && tar -xzf /tmp/monitor.tar.gz --strip-components=1 -C /tmp/monitor \
    && cp -a /tmp/monitor/html/. /var/www/html/ \
    && cp /tmp/monitor/LICENSE /tmp/monitor/COPYRIGHT /usr/local/share/doc/rysen-dashboard/ \
    && rm -rf /tmp/monitor /tmp/monitor.tar.gz \
    && install -d -o www-data -g www-data /var/www/html/cache /var/log/rysen /var/lib/php/sessions

# Keep browser traffic on the TLS endpoint instead of connecting directly to :9000.
RUN php -r '$path = "/var/www/html/scripts/monitor.js"; \
    $source = file_get_contents($path); \
    $source = str_replace("window.location.hostname + \":9000\"", "window.location.host + \"/wss/\"", $source, $count); \
    if ($count !== 1 || file_put_contents($path, $source) === false) { \
        fwrite(STDERR, "Cannot configure dashboard WebSocket URL\n"); exit(1); \
    }'

COPY apache.conf /etc/apache2/conf-enabled/rysen-dashboard.conf
COPY php.ini /usr/local/etc/php/conf.d/rysen-dashboard.ini

HEALTHCHECK --interval=30s --timeout=5s --start-period=15s --retries=3 \
    CMD php -r '$page = file_get_contents("http://127.0.0.1/index.php"); exit($page !== false && str_contains($page, "dashboard-pane") ? 0 : 1);'
