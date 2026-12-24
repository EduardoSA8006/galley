/// Os apps do medidor no celular.
library;

/// Prefixo dos apps do medidor, sem o ponto final.
const String appOrg = 'online.eduardoalves.galleybench';

/// As variantes. O `c` serve só para pôr a mesma versão dos dois lados.
const Set<String> variantSlots = {'a', 'b', 'c'};

/// Pacote Android da variante [slot].
String packageOf(String slot) => '$appOrg.$slot';
