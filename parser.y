/* O Bison copia estes tipos para parser.tab.h, que também é incluído pelo Flex. */
%code requires {
    /* Linha e coluna em que o Flex reconheceu o token. */
    typedef struct { int linha, coluna; } Posicao;
    /* Índice na tabela do Flex e posição desta ocorrência do nome. */
    typedef struct { int id; Posicao posicao; } Identificador;
    /* Grafia do operador e posição usada nos diagnósticos. */
    typedef struct { const char *texto; Posicao posicao; } Operador;
    /* Tipos da linguagem. INVALIDO indica que a análise já encontrou um erro. */
    typedef enum { INVALIDO, INTEIRO, DECIMAL } Tipo;
    /* Tipo e endereço do valor no IR. O endereço pode ser um literal, uma variável ou um temporário. */
    typedef struct { Tipo tipo; const char *endereco; } Expressao;
    /* Rótulos para voltar ao teste e para sair do laço. */
    typedef struct { const char *inicio, *fim; } Laco;
    /* Temporário do resultado lógico e rótulo para encerrar sua avaliação. */
    typedef struct { Expressao valor; const char *fim; } Logico;
    
    const char *guardar_texto(const char *texto);
}

%{
    /*------------------------------ Definições ------------------------------*/
    #include "parser.tab.h"
    #include <stdio.h>
    #include <stdlib.h>
    #include <string.h>
    
    /* Variáveis e funções externas presentes em lexer.l */
    extern FILE *yyin;
    extern char *yytext;
    extern int linha_token, coluna_token, houve_erro_lexico;
    extern const char *nome_id(int id);
    extern void imprimir_tabela_simbolos(void);
    int yylex(void);
    void yyerror(const char *mensagem);
    
    /* Representa uma instrução do IR. Campos sem uso na operação recebem NULL. */
    typedef struct { const char *op, *a, *b, *destino; } Quadrupla;
    /* Cada entrada liga o índice léxico ao escopo, ao tipo e ao endereço da variável. */
    typedef struct { int id, nivel; Expressao valor; } Declaracao;
    
    /* Variáveis auxiliares para indicar se houve erro sintático ou semântico. */
    #define MAX_INSTRUCOES 100000
    Quadrupla codigo[MAX_INSTRUCOES];
    
    #define MAX_DECLARACOES_ATIVAS 100000
    Declaracao declaracoes[MAX_DECLARACOES_ATIVAS];
    
    /* Gera endereços únicos mesmo quando dois blocos declaram o mesmo nome. */
    int numero_declaracao = 0;
    /* Quantidade de entradas visíveis. As declarações do bloco atual ficam no fim do vetor. */
    int ativas = 0;
    int instrucoes = 0;
    int temporarios = 0;
    int rotulos = 0;
    int houve_erro_sintatico = 0;
    int houve_erro_semantico = 0;
    int nivel = 0;
    Tipo tipo_declarado;
    
    Expressao declarar(Identificador nome);
    Expressao buscar(Identificador nome);
    Expressao binario(Operador op, Expressao a, Expressao b, int comparacao);
    Expressao unario(const char *op, Expressao a, Tipo tipo);
    Expressao terminar_logico(Logico contexto, Expressao b, int disjuncao);
    void fechar_escopo(void);
    void atribuir(Expressao destino, Expressao valor, Posicao pos);
    void emitir(const char *op, const char *a, const char *b, const char *destino);
    const char *rotulo(void);
    Logico iniciar_logico(Expressao a, int disjuncao);
    
    /* Resultado usado para propagar um erro sem gerar diagnósticos em cascata. */
    const Expressao erro = {INVALIDO, NULL};
    %}
    
    /* A união lista os tipos de valores que o Bison guarda para tokens e regras.
    * O Flex escreve o atributo em yylval. As marcas entre < > selecionam o
    * campo usado por cada token (%token) ou não terminal (%type). */
   %union {
    Tipo tipo;
    Identificador identificador;
    Operador operador;
    const char *texto;
    Expressao expr;
    Laco laco;
    Logico logico;
}

/* Tokens */
%token <tipo> TIPO
%token <identificador> ID
%token <texto> NUMERO_INTEIRO NUMERO_DECIMAL
%token <operador> RELOP_IGUALDADE RELOP_ORDEM MAIS MENOS MULT DIV MOD ATRIBUICAO
%token IF ELSE WHILE PRINT READ E OU NAO
%token PONTO_VIRGULA VIRGULA ABRE_PARENTESES FECHA_PARENTESES ABRE_CHAVES FECHA_CHAVES ERRO_LEX
/* Tipos dos valores devolvidos pelas regras que têm ações semânticas. */
%type <expr> expressao nome_declarado
%type <texto> teste_if alternativa inicio_while
%type <laco> teste_while

/* Precedência crescente e associatividade dos operadores. */
%left OU
%left E
%left RELOP_IGUALDADE
%left RELOP_ORDEM
%left MAIS MENOS
%left MULT DIV MOD
%right NAO MENOS_UN

/* Resolve ambiguidade na condicional sem blocos */
%nonassoc IFX
%nonassoc ELSE

%%

/* O programa é uma sequência de declarações e comandos.
* Nas ações, $1, $2 etc. acessam os valores dos símbolos da direita e
* $$ define o valor da regra. Uma ação no meio da regra também ocupa uma posição. */
programa
: lista_itens
;

lista_itens
    : /* vazio */
    | lista_itens item
    /* Recupera comandos e declarações até o próximo ponto e vírgula. */
    | lista_itens error PONTO_VIRGULA
      { yyerrok; }
    ;

item
    : declaracao
    | comando
    ;

/* Declarações */
/* Guarda o tipo antes de reconhecer os nomes da lista, como em int a, b;. */
declaracao
    : TIPO { tipo_declarado = $1; } lista_declaradores PONTO_VIRGULA
    ;

lista_declaradores
    : declarador
    | lista_declaradores VIRGULA declarador
    ;

/* Um nome pode vir sozinho ou receber um valor inicial com as regras de atribuição. */
declarador
    : nome_declarado
    | nome_declarado ATRIBUICAO expressao
      { atribuir($1, $3, $2.posicao); }
    ;

/* Cadastra o nome no escopo atual antes de analisar seu inicializador. */
nome_declarado
    : ID { $$ = declarar($1); }
    ;

/* Comandos */
comando
    : atribuicao
    | condicional
    | repeticao
    | impressao
    | leitura
    | bloco
    ;

/* Busca o destino e usa a posição de = se os tipos forem incompatíveis. */
atribuicao
    : ID ATRIBUICAO expressao PONTO_VIRGULA
      {
          Expressao destino = buscar($1);
          atribuir(destino, $3, $2.posicao);
      }
    ;

/* %prec IFX permite que ELSE se associe ao IF aberto mais próximo. */
condicional
    : teste_if item %prec IFX { emitir(":", NULL, NULL, $1); }
    | alternativa item        { emitir(":", NULL, NULL, $1); }
    ;

/* Se a condição for zero, desvia para o else ou para o fim do if. */
teste_if
    : IF ABRE_PARENTESES expressao FECHA_PARENTESES
      {
          $$ = rotulo();
          emitir("ifFalse", $3.endereco, NULL, $$);
      }
    ;

/* O ramo verdadeiro salta sobre o else. O rótulo falso marca o início da alternativa. */
alternativa
    : teste_if item ELSE
      {
          $$ = rotulo();
          emitir("goto", NULL, NULL, $$);
          emitir(":", NULL, NULL, $1);
      }
    ;

/* Ao terminar o corpo, volta ao início do teste e marca a saída do laço. */
repeticao
    : teste_while item
      {
          emitir("goto", NULL, NULL, $1.inicio);
          emitir(":", NULL, NULL, $1.fim);
      }
    ;

/* Marca o início antes de gerar a condição, para recalculá-la a cada volta. */
inicio_while
    : WHILE
      {
          $$ = rotulo();
          emitir(":", NULL, NULL, $$);
      }
    ;

/* Gera o desvio de saída e devolve os dois rótulos à regra de repetição. */
teste_while
    : inicio_while ABRE_PARENTESES expressao FECHA_PARENTESES
      {
          $$.inicio = $1;
          $$.fim = rotulo();
          emitir("ifFalse", $3.endereco, NULL, $$.fim);
      }
    ;

/* O IR imprime o valor produzido pela expressão. */
impressao
    : PRINT ABRE_PARENTESES expressao FECHA_PARENTESES PONTO_VIRGULA
      { emitir("print", $3.endereco, NULL, NULL); }
    ;

/* A leitura grava no endereço de uma variável declarada. */
leitura
    : READ ABRE_PARENTESES ID FECHA_PARENTESES PONTO_VIRGULA
      {
          Expressao destino = buscar($3);
          emitir("read", NULL, NULL, destino.endereco);
      }
    ;

bloco
    : abertura lista_itens FECHA_CHAVES { fechar_escopo(); }
    /* Recupera comandos e declarações até o próximo fecha chaves (fim de um bloco). */
    | abertura lista_itens error FECHA_CHAVES
      {
          fechar_escopo();
          yyerrok;
      }
    ;

/* Entra no novo escopo assim que reconhece a chave de abertura. */
abertura
    : ABRE_CHAVES { nivel = nivel + 1; }
    ;

/*
 * Expressão
 * As ações de OU e E emitem os desvios antes de analisar o operando direito.
 * $<logico>3 recupera o contexto guardado pela ação intermediária.
 * Operações binárias recebem 1 quando são comparações e 0 quando são aritméticas.
 * Parênteses repassam o valor interno. IDs e números fornecem tipo e endereço.
 * As declarações de precedência acima resolvem as ambiguidades.
 * MENOS_UN distingue quando MENOS representa sinal de negativo ao invés da subtração de duas expressões.
 */
expressao
    : expressao OU { $<logico>$ = iniciar_logico($1, 1); } expressao { $$ = terminar_logico($<logico>3, $4, 1); }
    | expressao E  { $<logico>$ = iniciar_logico($1, 0); } expressao { $$ = terminar_logico($<logico>3, $4, 0); }
    | expressao RELOP_IGUALDADE expressao { $$ = binario($2, $1, $3, 1); }
    | expressao RELOP_ORDEM expressao     { $$ = binario($2, $1, $3, 1); }
    | expressao MAIS expressao  { $$ = binario($2, $1, $3, 0); }
    | expressao MENOS expressao { $$ = binario($2, $1, $3, 0); }
    | expressao MULT expressao  { $$ = binario($2, $1, $3, 0); }
    | expressao DIV expressao   { $$ = binario($2, $1, $3, 0); }
    | expressao MOD expressao   { $$ = binario($2, $1, $3, 0); }
    | NAO expressao { $$ = unario("not", $2, INTEIRO); }
    | MENOS expressao %prec MENOS_UN { $$ = unario("minus", $2, $2.tipo); }
    | ABRE_PARENTESES expressao FECHA_PARENTESES { $$ = $2; }
    | ID { $$ = buscar($1); }
    | NUMERO_INTEIRO { $$.tipo = INTEIRO; $$.endereco = $1; }
    | NUMERO_DECIMAL { $$.tipo = DECIMAL; $$.endereco = $1; }
    ;

%%

/*-------------------------- Funções auxiliares --------------------------*/

/* Encerra a compilação quando um limite ou falha de memória impede continuar. */
void falha(const char *mensagem) {
    fprintf(stderr, "Erro de compilação: %s.\n", mensagem);
    exit(EXIT_FAILURE);
}

const char *guardar_texto(const char *texto) {
    /* A cópia permanece válida até o fim da compilação deste arquivo. */
    char *copia = strdup(texto);
    if (copia == NULL) {
        falha("memória insuficiente");
    }
    return copia;
}

/* Registra um erro semântico e usa a posição guardada pelo Flex. */
void diagnostico(Posicao pos, const char *mensagem, const char *nome) {
    houve_erro_semantico = 1;
    fprintf(stderr, "Erro semântico na linha %d, coluna %d: %s '%s'.\n",
            pos.linha, pos.coluna, mensagem, nome);
}


/* Verifica redeclaração no nível atual e cadastra o nome com seu tipo e endereço. */
Expressao declarar(Identificador nome) {
    for (int i = ativas - 1; i >= 0 && declaracoes[i].nivel == nivel; i = i - 1) {
        if (declaracoes[i].id == nome.id) {
            diagnostico(nome.posicao, "redeclarado no mesmo escopo", nome_id(nome.id));
            return erro;
        }
    }
    if (ativas == MAX_DECLARACOES_ATIVAS) {
        diagnostico(nome.posicao, "limite de declarações ativas atingido em", nome_id(nome.id));
        return erro;
    }
    char endereco[128]; /* ID de até 100 caracteres, separador e número. */
    Expressao valor;
    numero_declaracao = numero_declaracao + 1;
    sprintf(endereco, "%s_%d", nome_id(nome.id), numero_declaracao);
    valor.tipo = tipo_declarado;
    valor.endereco = guardar_texto(endereco);
    declaracoes[ativas].id = nome.id;
    declaracoes[ativas].nivel = nivel;
    declaracoes[ativas].valor = valor;
    ativas = ativas + 1;
    return valor;
}

/* Busca do fim para o começo para encontrar primeiro a declaração mais interna. */
Expressao buscar(Identificador nome) {
    for (int i = ativas - 1; i >= 0; i = i - 1) {
        if (declaracoes[i].id == nome.id) {
            return declaracoes[i].valor;
        }
    }
    diagnostico(nome.posicao, "identificador não declarado", nome_id(nome.id));
    return erro;
}

/* Remove as declarações do bloco encerrado e volta ao nível anterior. */
void fechar_escopo(void) {
    while (ativas > 0 && declaracoes[ativas - 1].nivel == nivel) {
        ativas = ativas - 1;
    }
    nivel = nivel - 1;
}


/* Cria nomes como L1 para rótulos e t1 para temporários. */
const char *numerado(char prefixo, int numero) {
    char nome[32];
    sprintf(nome, "%c%d", prefixo, numero);
    return guardar_texto(nome);
}

/* Reserva um rótulo para servir de destino de um desvio. */
const char *rotulo(void) {
    rotulos = rotulos + 1;
    return numerado('L', rotulos);
}

/* Reserva um endereço para guardar o resultado de uma operação. */
Expressao temporario(Tipo tipo) {
    Expressao resultado;
    temporarios = temporarios + 1;
    resultado.tipo = tipo;
    resultado.endereco = numerado('t', temporarios);
    return resultado;
}

/* Acrescenta a instrução ao vetor. O IR só é impresso após uma análise válida. */
void emitir(const char *op, const char *a, const char *b, const char *destino) {
    if (houve_erro_semantico || houve_erro_sintatico || houve_erro_lexico) return;
    if (instrucoes == MAX_INSTRUCOES) {
        falha("limite de instruções intermediárias atingido");
    }
    codigo[instrucoes].op = op;
    codigo[instrucoes].a = a;
    codigo[instrucoes].b = b;
    codigo[instrucoes].destino = destino;
    instrucoes = instrucoes + 1;
}

/* Aplica a operação a um único valor e guarda o resultado em um temporário. */
Expressao unario(const char *op, Expressao a, Tipo tipo) {
    if (a.tipo == INVALIDO) {
        return erro;
    }
    Expressao r = temporario(tipo);
    emitir(op, a.endereco, NULL, r.endereco);
    return r;
}

/* Gera uma conversão quando o destino precisa de decimal e o valor é inteiro. */
Expressao alargar(Expressao a, Tipo destino) {
    if (a.tipo == INTEIRO && destino == DECIMAL) {
        return unario("(float)", a, DECIMAL);
    }
    return a;
}

/* Verifica o módulo, converte os operandos ao tipo comum e gera a operação. */
Expressao binario(Operador op, Expressao a, Expressao b, int comparacao) {
    if (a.tipo == INVALIDO || b.tipo == INVALIDO) {
        return erro;
    }
    Tipo comum = INTEIRO;
    if (a.tipo == DECIMAL || b.tipo == DECIMAL) {
        comum = DECIMAL;
    }
    if (op.texto[0] == '%' && comum != INTEIRO) {
        diagnostico(op.posicao, "operandos devem ser inteiros para", op.texto);
        return erro;
    }
    Expressao esquerda = alargar(a, comum);
    Expressao direita = alargar(b, comum);
    Tipo tipo_resultado = comum;
    if (comparacao) {
        tipo_resultado = INTEIRO;
    }
    Expressao resultado = temporario(tipo_resultado);
    emitir(op.texto, esquerda.endereco, direita.endereco, resultado.endereco);
    return resultado;
}

/* Verifica se o valor cabe no tipo do destino e gera a cópia após a conversão necessária. */
void atribuir(Expressao destino, Expressao valor, Posicao pos) {
    if (destino.tipo == INVALIDO || valor.tipo == INVALIDO) return;
    if (destino.tipo == INTEIRO && valor.tipo == DECIMAL) {
        diagnostico(pos, "atribuição de float a int em", "=");
        return;
    }
    Expressao valor_convertido = alargar(valor, destino.tipo);
    emitir("=", valor_convertido.endereco, NULL, destino.endereco);
}

/* Em OU, pula o segundo operando se o primeiro for verdadeiro. Em E, pula se for falso. */
Logico iniciar_logico(Expressao a, int disjuncao) {
    Logico c = {erro, NULL};
    if (a.tipo == INVALIDO) {
        return c;
    }
    c.valor = temporario(INTEIRO);
    c.fim = rotulo();
    if (disjuncao) {
        emitir("=", "1", NULL, c.valor.endereco);
        const char *direita = rotulo();
        emitir("ifFalse", a.endereco, NULL, direita);
        emitir("goto", NULL, NULL, c.fim);
        emitir(":", NULL, NULL, direita);
    } else {
        emitir("=", "0", NULL, c.valor.endereco);
        emitir("ifFalse", a.endereco, NULL, c.fim);
    }
    return c;
}

/* Usa o segundo valor para completar o resultado em 0 ou 1 e marca o fim da expressão. */
Expressao terminar_logico(Logico c, Expressao b, int disjuncao) {
    if (c.valor.tipo == INVALIDO || b.tipo == INVALIDO) {
        return erro;
    }
    if (disjuncao) {
        const char *falso = rotulo();
        emitir("ifFalse", b.endereco, NULL, falso);
        emitir("goto", NULL, NULL, c.fim);
        emitir(":", NULL, NULL, falso);
        emitir("=", "0", NULL, c.valor.endereco);
    } else {
        emitir("ifFalse", b.endereco, NULL, c.fim);
        emitir("=", "1", NULL, c.valor.endereco);
    }
    emitir(":", NULL, NULL, c.fim);
    return c.valor;
}

/* Formata as instruções do vetor na ordem em que foram geradas. */
void imprimir_ir(void) {
    printf("\n===== CÓDIGO INTERMEDIÁRIO =====\n");
    for (int i = 0; i < instrucoes; i = i + 1) {
        Quadrupla q = codigo[i];
        if (q.b != NULL) {
            printf("%s = %s %s %s\n", q.destino, q.a, q.op, q.b);
        } else if (strcmp(q.op, "=") == 0) {
            printf("%s = %s\n", q.destino, q.a);
        } else if (strcmp(q.op, ":") == 0) {
            printf("%s:\n", q.destino);
        } else if (strcmp(q.op, "ifFalse") == 0) {
            printf("ifFalse %s goto %s\n", q.a, q.destino);
        } else if (strcmp(q.op, "print") == 0) {
            printf("print %s\n", q.a);
        } else if (q.a == NULL) {
            printf("%s %s\n", q.op, q.destino);
        } else {
            printf("%s = %s %s\n", q.destino, q.op, q.a);
        }
    }
}

/* O Bison chama esta função quando o próximo token não se encaixa na gramática. */
void yyerror(const char *mensagem) {
    houve_erro_sintatico = 1;

    /* Tratamento para caso o simbolo inesperado seja o final do arquivo */
    if (yytext[0] == '\0') {
        fprintf(stderr, "Erro sintático de fim de arquivo na linha %d, coluna %d: %s.\n", linha_token, coluna_token, mensagem);
    } else {
        fprintf(stderr, "Erro sintático na linha %d, coluna %d, próximo a \"%s\": %s.\n", linha_token, coluna_token, yytext, mensagem);
    }
}

/* Abre o arquivo, chama o parser e decide o resultado da compilação. */
int main(int argc, char *argv[]) {
    int resultado;

    if (argc != 2) {
        fprintf(stderr, "Uso: %s <arquivo-fonte>\n", argv[0]);
        return 1;
    }

    yyin = fopen(argv[1], "r");
    if (yyin == NULL) {
        fprintf(stderr, "Erro: não foi possível abrir o arquivo '%s'.\n", argv[1]);
        return 1;
    }

    resultado = yyparse();
    fclose(yyin);

    imprimir_tabela_simbolos();

    int valido = resultado == 0 && !houve_erro_lexico && !houve_erro_sintatico && !houve_erro_semantico;
    if (valido) {
        printf("Análise sintática e semântica concluída com sucesso.\n");
        imprimir_ir();
        return 0;
    }

    printf("Análise concluída com erros.\n");
    return 1;
}
