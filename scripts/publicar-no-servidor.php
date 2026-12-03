<?php
/*
 * Publica um instalador do NN Cloud pelo terminal: o MESMO caminho da tela
 * Sistema → NN Cloud → Aplicativo, para um arquivo que já está no servidor.
 *
 *   1. o drive de sistema dos instaladores (criado na primeira vez, como na tela);
 *   2. o envio direto ao bucket (Envios::iniciar → cada parte por URL assinada →
 *      Envios::concluir): o S3 confere o sha256 de cada parte e o servidor confere
 *      tamanho e checksum no fim — nada de atalho que pule essas conferências;
 *   3. o setting do pacote e o aviso de versão nova (push), como o appPublicar.
 *
 * Roda NO SERVIDOR, lido pela entrada padrão (o script não precisa estar lá):
 *   scp -i ~/.ssh/nnconecta NN-Cloud-1.3.1-Windows.exe ubuntu@52.67.111.122:/tmp/
 *   ssh -i ~/.ssh/nnconecta ubuntu@52.67.111.122 \
 *     "cd /var/www/noc.nortonnunes.com.br && sudo -u www-data php -- windows 1.3.1 /tmp/NN-Cloud-1.3.1-Windows.exe" \
 *     < scripts/publicar-no-servidor.php
 * (o scripts/publicar.sh faz os dois passos para uma pasta inteira).
 *
 * <so> = windows | macos | linux. O pacote sai da extensão (.deb → Linux principal,
 * .tar.gz → Linux "tar"). Quem publica: --usuario=<e-mail>; sem ele, o primeiro
 * gerente do drive dos instaladores. Mesma versão já publicada só é trocada com --forcar.
 */
declare(strict_types=1);

if (PHP_SAPI !== 'cli') { exit(1); }
require getcwd() . '/bootstrap.php';
ini_set('display_errors', 'stderr');   // o bootstrap esconde os erros: aqui eles têm de aparecer

use App\Core\Database;
use App\Core\DbCloud;
use App\Core\NnCloud\Acesso;
use App\Core\NnCloud\AvisoVersao;
use App\Core\NnCloud\Config;
use App\Core\NnCloud\Envios;
use App\Core\NnCloud\Espacos;
use App\Core\NnCloud\Impressao;
use App\Core\NnCloud\Sujeitos;
use App\Models\Setting;

function falha(string $m): never { fwrite(STDERR, "ERRO: $m\n"); exit(2); }

$forcar = false;
$email = '';
$pos = [];
foreach (array_slice($argv, 1) as $a) {
    if ($a === '--forcar') {
        $forcar = true;
    } elseif (str_starts_with($a, '--usuario=')) {
        $email = trim(substr($a, 10));
    } else {
        $pos[] = $a;
    }
}
[$so, $versao, $origem] = $pos + ['', '', ''];

if (!isset(Config::PLATAFORMAS[$so])) falha("sistema inválido ($so): use " . implode(' | ', array_keys(Config::PLATAFORMAS)));
// A mesma regra do appPublicar.
if (preg_match('/^[0-9]+\.[0-9]+\.[0-9]+([-+][0-9A-Za-z.]+)?$/', $versao) !== 1) falha("versão inválida ($versao)");
if (!is_file($origem) || !is_readable($origem)) falha("arquivo não encontrado: $origem");
if (Config::s3Modo() === '') falha('o envio ao NN Cloud não está liberado (Sistema → NN Cloud → Testes)');

$nome = basename($origem);
$pacote = null;
foreach (Config::PACOTES[$so] as $v => $info) {
    if (Config::extensaoDoPacote($so, (string) $v, $nome)) {
        $pacote = (string) $v;
        break;
    }
}
if ($pacote === null) {
    falha("o $so aceita: " . implode(' · ', array_map(static fn (array $i): string => $i['aceita'], Config::PACOTES[$so])));
}
$rotulo = Config::PLATAFORMAS[$so] . ($pacote !== '' ? ' (' . Config::PACOTES[$so][$pacote]['tipo'] . ')' : '');

$antes = Config::instalador($so, $pacote);
if ($antes !== null && $antes['versao'] === $versao && !$forcar) {
    echo "Já publicado: $rotulo $versao (use --forcar para substituir)\n";
    exit(0);
}

// Quem publica (fica como autor do arquivo no drive e do aviso).
$driveId = Config::driveInstaladores();
$drive = $driveId > 0 ? Espacos::find($driveId) : null;
if ($drive !== null && $drive['excluido_em'] !== null) {
    $drive = null;
}
if ($email !== '') {
    $user = Database::first('SELECT * FROM users WHERE email = ? AND is_active = 1', [$email]);
    if ($user === null) falha("usuário ativo não encontrado: $email");
} else {
    $uid = $drive !== null ? (int) DbCloud::valor(
        "SELECT sujeito_id FROM cloud_membros WHERE espaco_id = ? AND sujeito_tipo = 'usuario' AND papel = 'gerente' ORDER BY id LIMIT 1",
        [(int) $drive['id']]
    ) : 0;
    $user = $uid > 0 ? Database::first('SELECT * FROM users WHERE id = ? AND is_active = 1', [$uid]) : null;
    if ($user === null) falha('informe quem publica: --usuario=<e-mail>');
}

// O drive dos instaladores, como o appPreparar da tela.
if ($drive === null) {
    $drive = Espacos::criarDrive('NN Cloud — instaladores', $user);
    Setting::set(Config::APP_DRIVE, (string) (int) $drive['id']);
} elseif (Acesso::papelNoEspaco($drive, $user) < Acesso::EDITOR) {
    Espacos::definirMembro((int) $drive['id'], Sujeitos::resolver('u:' . (int) $user['id']), 'gerente', $user);
    Acesso::esquecer();   // o papel acima ficou guardado na memória da requisição
}

$partes = Impressao::partesDoArquivo($origem);
if ($partes === null) falha("não consegui ler $origem");
$tamanho = (int) filesize($origem);
$mime = function_exists('finfo_open') ? (string) (new finfo(FILEINFO_MIME_TYPE))->file($origem) : '';
$ctx = ['origem' => 'web', 'computador' => 'terminal do servidor'];

try {
    $r = Envios::iniciar($user, [
        'espaco_id' => (int) $drive['id'], 'pasta_id' => null, 'nome' => $nome, 'tamanho' => $tamanho,
        'impressao' => Impressao::dePartes($partes), 'partes' => $partes, 'mime' => $mime,
    ], $ctx);

    if (!empty($r['reaproveitado'])) {
        $item = $r['item'];   // o mesmo conteúdo já estava no drive: nada sobe
    } else {
        $id = (string) $r['envio'];
        $urls = $r['partes'];
        $f = fopen($origem, 'rb');
        if ($f === false) falha("não consegui abrir $origem");
        $n = 1;
        while ($n <= (int) $r['n_partes']) {
            if ($urls === []) {
                $urls = Envios::estado($id, $user, $n)['partes'] ?? [];
                if ($urls === []) falha("o servidor não devolveu o endereço da parte $n");
            }
            $p = array_shift($urls);
            fseek($f, (int) $p['inicio']);
            $bytes = (int) $p['tamanho'] > 0 ? (string) fread($f, (int) $p['tamanho']) : '';
            enviarParte($p, $bytes);
            echo '.';
            $n = (int) $p['n'] + 1;
        }
        fclose($f);
        echo "\n";
        $item = Envios::concluir($id, $user, $ctx)['item'];
    }
} catch (\DomainException $e) {
    falha($e->getMessage());
}

// O setting do pacote — os mesmos campos do appPublicar.
Setting::set(Config::chaveInstalador($so, $pacote), (string) json_encode([
    'versao' => $versao, 'nome' => (string) $item['nome'], 'storage_key' => (string) $item['storage_key'],
    'tamanho' => (int) $item['tamanho'], 'sha256' => (string) $item['impressao'], 'em' => date('Y-m-d H:i:s'), 'item_id' => (int) $item['id'],
]));
logger('NN Cloud: instalador publicado', ['so' => $so, 'pacote' => $pacote, 'versao' => $versao, 'por' => (int) $user['id'], 'via' => 'terminal']);
$avisados = $pacote === '' && ($antes['versao'] ?? null) !== $versao ? AvisoVersao::publicada($so, $versao, (int) $user['id']) : 0;

printf("Publicado: %s %s · %s · %d bytes · impressão %s · antes %s · avisados %d\n",
    $rotulo, $versao, (string) $item['nome'], (int) $item['tamanho'], (string) $item['impressao'],
    $antes['versao'] ?? '(nenhuma)', $avisados);

/**
 * Uma parte para a URL assinada (PUT), com os cabeçalhos que o servidor mandou
 * (o checksum da parte). Três tentativas; o S3 recusa bytes diferentes.
 */
function enviarParte(array $p, string $bytes): void
{
    $cab = ['Expect:', 'Content-Type:'];   // sem o 100-continue e sem o tipo padrão do cURL
    foreach (($p['cabecalhos'] ?? []) as $k => $v) {
        $cab[] = $k . ': ' . $v;
    }
    $erro = '';
    for ($t = 1; $t <= 3; $t++) {
        $ch = curl_init((string) $p['url']);
        curl_setopt_array($ch, [
            CURLOPT_CUSTOMREQUEST  => 'PUT',
            CURLOPT_POSTFIELDS     => $bytes,
            CURLOPT_HTTPHEADER     => $cab,
            CURLOPT_RETURNTRANSFER => true,
            CURLOPT_FOLLOWLOCATION => false,
            CURLOPT_SSL_VERIFYPEER => true,
            CURLOPT_SSL_VERIFYHOST => 2,
            CURLOPT_CONNECTTIMEOUT => 20,
            CURLOPT_TIMEOUT        => 300,
        ]);
        $corpo = curl_exec($ch);
        $http = (int) curl_getinfo($ch, CURLINFO_RESPONSE_CODE);
        if ($corpo !== false && $http >= 200 && $http < 300) {
            return;
        }
        $erro = $corpo === false ? curl_error($ch) : 'HTTP ' . $http . ' ' . mb_substr(strip_tags((string) $corpo), 0, 300);
        sleep($t * 2);
    }
    falha('a parte ' . (int) $p['n'] . ' não subiu: ' . $erro);
}
