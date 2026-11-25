<?php

// Healthcheck interno do container app: verifica se o php-fpm está de pé.
// Usado pelo healthcheck do docker-compose (php docker/fpm-health.php).
$socket = @stream_socket_client('tcp://127.0.0.1:9000', $errno, $errstr, 2);
if ($socket) {
    fclose($socket);
    exit(0);
}
fwrite(STDERR, "php-fpm indisponivel: $errstr\n");
exit(1);
