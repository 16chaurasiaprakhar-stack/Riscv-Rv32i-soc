#include <stdint.h>

typedef enum { Ident_1 = 0, Ident_2 = 1, Ident_3 = 2, Ident_4 = 3, Ident_5 = 4 } Enumeration;

typedef struct record {
    struct record *Ptr_Comp;
    Enumeration Discr;
    union {
        struct {
            Enumeration Enum_Comp;
            int32_t Int_Comp;
            char Str_Comp[32];
        } var_1;
        struct {
            Enumeration E_Comp_2;
            char Str_2_Comp[32];
        } var_2;
        struct {
            char Ch_1_Comp;
            char Ch_2_Comp;
        } var_3;
    } variant;
} Rec_Type;

static Rec_Type rec_pool[2];
static Rec_Type *Ptr_Glob;
static Rec_Type *Next_Ptr_Glob;
static int32_t Int_Glob;
static int32_t Bool_Glob;
static char Ch_1_Glob;
static char Ch_2_Glob;
static int32_t Arr_1_Glob[20];
static int32_t Arr_2_Glob[16][16];

static void str_copy(char *dst, const char *src) {
    while ((*dst++ = *src++) != '\0') {}
}

static int str_cmp(const char *a, const char *b) {
    while (*a && (*a == *b)) {
        ++a;
        ++b;
    }
    return (int)(uint8_t)*a - (int)(uint8_t)*b;
}

static __attribute__((noinline)) void Proc_6(Enumeration Enum_Val_Par, Enumeration *Enum_Ref_Par) {
    *Enum_Ref_Par = Enum_Val_Par;
    if (Enum_Val_Par == Ident_3) *Enum_Ref_Par = Ident_2;
    switch (Enum_Val_Par) {
        case Ident_1: *Enum_Ref_Par = Ident_1; break;
        case Ident_2: *Enum_Ref_Par = (Int_Glob > 100) ? Ident_1 : Ident_4; break;
        case Ident_3: *Enum_Ref_Par = Ident_2; break;
        case Ident_4: break;
        case Ident_5: *Enum_Ref_Par = Ident_3; break;
    }
}

static __attribute__((noinline)) void Proc_7(int32_t Int_1_Par, int32_t Int_2_Par, int32_t *Int_Par_Ref) {
    int32_t Int_Loc = Int_1_Par + 2;
    *Int_Par_Ref = Int_2_Par + Int_Loc;
}

static __attribute__((noinline)) void Proc_8(int32_t Arr_1[20], int32_t Arr_2[16][16], int32_t Int_1, int32_t Int_2) {
    int32_t Int_Loc = Int_1 + 5;
    Arr_1[Int_Loc] = Int_2;
    Arr_1[Int_Loc + 1] = Arr_1[Int_Loc];
    Arr_1[Int_Loc + 5] = Int_Loc;
    for (int32_t i = Int_Loc; i <= Int_Loc + 1; ++i) {
        Arr_2[Int_Loc][i & 7] = Int_Loc;
    }
    Arr_2[Int_Loc][(Int_Loc - 1) & 7] += 1;
    Arr_2[Int_Loc + 2][Int_Loc & 7] = Arr_1[Int_Loc];
}

static __attribute__((noinline)) Enumeration Func_1(char Ch_1, char Ch_2) {
    if (Ch_2 != Ch_1) return Ident_1;
    Ch_1_Glob = Ch_1;
    return Ident_2;
}

static __attribute__((noinline)) int32_t Func_2(const char *Str_1, const char *Str_2) {
    int32_t Int_Loc = 2;
    char Ch_Loc = 'A';
    while (Int_Loc <= 2) {
        if (Func_1(Str_1[Int_Loc], Str_2[Int_Loc + 1]) == Ident_1) {
            Ch_Loc = 'A';
            Int_Loc += 1;
        }
    }
    if (Ch_Loc >= 'W' && Ch_Loc < 'Z') Int_Loc = 7;
    if (Ch_Loc == 'R') return 1;
    if (str_cmp(Str_1, Str_2) > 0) {
        Int_Loc += 7;
        Int_Glob = Int_Loc;
        return 1;
    }
    return 0;
}

static __attribute__((noinline)) void Proc_1(Rec_Type *Ptr_Val_Par) {
    Rec_Type *Next_Record = Ptr_Val_Par->Ptr_Comp;
    *Next_Record = *Ptr_Glob;
    Ptr_Val_Par->variant.var_1.Int_Comp = 5;
    Next_Record->variant.var_1.Int_Comp = Ptr_Val_Par->variant.var_1.Int_Comp;
    Next_Record->Ptr_Comp = Ptr_Val_Par->Ptr_Comp;
    if (Next_Record->Discr == Ident_1) {
        Next_Record->variant.var_1.Int_Comp = 6;
        Proc_6(Ptr_Val_Par->variant.var_1.Enum_Comp, &Next_Record->variant.var_1.Enum_Comp);
        Next_Record->Ptr_Comp = Ptr_Glob->Ptr_Comp;
        Proc_7(Next_Record->variant.var_1.Int_Comp, 10, &Next_Record->variant.var_1.Int_Comp);
    }
}

typedef int32_t (*mix_fn_t)(int32_t, int32_t);
static int32_t mix_add(int32_t a, int32_t b) { return a + b; }
static int32_t mix_xor(int32_t a, int32_t b) { return a ^ b; }
static int32_t mix_sub(int32_t a, int32_t b) { return a - b; }
static volatile mix_fn_t dispatch_tbl[3] = { mix_add, mix_xor, mix_sub };

int main(void) {
    Next_Ptr_Glob = &rec_pool[0];
    Ptr_Glob = &rec_pool[1];
    Ptr_Glob->Ptr_Comp = Next_Ptr_Glob;
    Ptr_Glob->Discr = Ident_1;
    Ptr_Glob->variant.var_1.Enum_Comp = Ident_3;
    Ptr_Glob->variant.var_1.Int_Comp = 40;
    str_copy(Ptr_Glob->variant.var_1.Str_Comp, "DHRYSTONE PROGRAM, SOME STRING");
    Arr_2_Glob[4][3] = 10;

    char Str_1_Loc[32];
    char Str_2_Loc[32];
    str_copy(Str_1_Loc, "DHRYSTONE PROGRAM, 1'ST STRING");

    int32_t acc = 0;
    for (int32_t run = 1; run <= 20; ++run) {
        Ch_1_Glob = 'A';
        Ch_2_Glob = 'B';
        Bool_Glob = (Func_1('A', 'B') == Ident_2);
        str_copy(Str_2_Loc, "DHRYSTONE PROGRAM, 2'ND STRING");
        Enumeration Enum_Loc = Ident_2;
        Bool_Glob = !Func_2(Str_1_Loc, Str_2_Loc);
        int32_t Int_1_Loc = 2;
        int32_t Int_2_Loc = 3;
        int32_t Int_3_Loc = 0;
        while (Int_1_Loc < Int_2_Loc) {
            Int_3_Loc = 5 * Int_1_Loc - Int_2_Loc;
            Proc_7(Int_1_Loc, Int_2_Loc, &Int_3_Loc);
            Int_1_Loc += 1;
        }
        Proc_8(Arr_1_Glob, Arr_2_Glob, Int_1_Loc, Int_3_Loc);
        Proc_1(Ptr_Glob);
        for (char ch = 'A'; ch <= Ch_2_Glob; ++ch) {
            if (Enum_Loc == Func_1(ch, 'C')) {
                Proc_6(Ident_1, &Enum_Loc);
            }
        }
        Int_2_Loc = Int_2_Loc * Int_1_Loc;
        Int_1_Loc = (Int_2_Loc >> 1) + Int_3_Loc;
        acc = dispatch_tbl[run % 3](acc, Int_1_Loc + Ptr_Glob->Ptr_Comp->variant.var_1.Int_Comp + run);
    }

    if (Int_Glob != 0) return 1;
    if (Bool_Glob != 1) return 2;
    if (Ptr_Glob->variant.var_1.Int_Comp != 5) return 3;
    if (Ptr_Glob->Ptr_Comp->variant.var_1.Int_Comp != 18) return 4;
    if (Arr_1_Glob[8] != 7) return 5;
    if (Arr_2_Glob[8][7] != 20) return 6;
    if (Arr_2_Glob[10][0] != 7) return 7;
    if (acc != -38) return 8;

    return 0;
}
