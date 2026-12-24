#include <type_traits>

// The size of *T*, making it complete, or 0 if it's declared only.
template< typename T, typename = void >
struct BindgenSize {
  static const unsigned long value = 0;
};

template< typename T >
struct BindgenSize<T, decltype(void(sizeof(T)))> {
  static const unsigned long value = sizeof(T);
};

template< typename T, bool complete = BindgenSize<T>::value != 0 >
struct BindgenTypeTraits {
  static const bool isDefaultConstructible = std::is_default_constructible<T>::value;
  static const bool isCopyConstructible = std::is_copy_constructible<T>::value;
};

template< typename T >
struct BindgenTypeTraits<T, false> {
  static const bool isDefaultConstructible = false;
  static const bool isCopyConstructible = false;
};

template< typename T >
struct BindgenTypeInfo {
  static const bool isDefaultConstructible = BindgenTypeTraits<T>::isDefaultConstructible;
  static const bool isCopyConstructible = BindgenTypeTraits<T>::isCopyConstructible;
};

// Instantiated for each class template instantiation *T* to inspect, with *I*
// being its index in the list of classes.  `size` makes *T* complete.
template< int I, typename T >
struct BindgenInstantiation {
  static const unsigned long size = BindgenSize<T>::value;
};
