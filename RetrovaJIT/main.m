// Point d'entrée de l'extension d'aide au JIT.
// Rétrova lui transmet l'adresse de sa connexion XPC (NSXPCListenerEndpoint) dans l'élément d'extension.
// Le décodeur XPC des extensions refuse par défaut ce type d'objet : on lève ce contrôle de classe
// dans ce seul processus d'aide, puis on passe la main au NSExtensionMain du système.

#import <Foundation/Foundation.h>
#import <dlfcn.h>
#import <objc/runtime.h>

static void RetrovaJITAcceptAnyClass(id self, SEL _cmd, id cls, id key, BOOL allowingInvocations)
{
    (void)self; (void)_cmd; (void)cls; (void)key; (void)allowingInvocations;
}

__attribute__((used, visibility("default")))
int NSExtensionMain(int argc, char *argv[])
{
    Class decoder = NSClassFromString(@"NSXPCDecoder");
    SEL check = NSSelectorFromString(@"_validateAllowedClass:forKey:allowingInvocations:");
    Method method = decoder ? class_getInstanceMethod(decoder, check) : NULL;
    if (method) method_setImplementation(method, (IMP)RetrovaJITAcceptAnyClass);

    int (*systemMain)(int, char **) = (int (*)(int, char **))dlsym(RTLD_NEXT, "NSExtensionMain");
    return systemMain ? systemMain(argc, argv) : 1;
}
