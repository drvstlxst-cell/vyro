#ifndef VYRO_REBIND_H
#define VYRO_REBIND_H

#ifdef __cplusplus
extern "C" {
#endif

/// Заменяет адреса указанной импортируемой функции во всех загруженных образах.
/// Возвращает число пропатченных слотов.
int vyro_rebind_symbol(const char *symbol, void *replacement);

#ifdef __cplusplus
}
#endif

#endif
